-- Caregiver-issued invitations (reverse linking) and per-link permissions.
-- Additive and idempotent: safe to run on an existing database; no data is
-- removed. Run after 003_accounts.sql.

-- ------------------------------------------------------------ permissions

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM information_schema.columns
                   WHERE table_name = 'caregiver_links' AND column_name = 'sos_alerts') THEN
        ALTER TABLE caregiver_links
            ADD COLUMN sos_alerts boolean NOT NULL DEFAULT false,
            ADD COLUMN live_location boolean NOT NULL DEFAULT false,
            ADD COLUMN share_memories boolean NOT NULL DEFAULT false,
            ADD COLUMN share_photos boolean NOT NULL DEFAULT false,
            ADD COLUMN show_activity boolean NOT NULL DEFAULT false,
            ADD COLUMN initiated_by text NOT NULL DEFAULT 'user'
                CHECK (initiated_by IN ('user', 'caregiver'));
        -- Links approved before this migration kept the behaviour they had:
        -- caregivers received SOS alerts and saw presence.
        UPDATE caregiver_links SET sos_alerts = true, show_activity = true
        WHERE status = 'active';
    END IF;
END $$;

-- Minimum by default: nothing is shared until the user turns it on.
ALTER TABLE caregiver_links ALTER COLUMN allow_calls SET DEFAULT false;

-- A caregiver's own short-lived code that a user can redeem.
CREATE TABLE IF NOT EXISTS caregiver_invites (
    caregiver_id uuid PRIMARY KEY REFERENCES accounts (id) ON DELETE CASCADE,
    invite_hash text NOT NULL UNIQUE CHECK (length(invite_hash) = 64),
    expires_at timestamptz NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE caregiver_invites ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON caregiver_invites FROM PUBLIC;

-- Failed code redemptions per account, to stop guessing even across IPs.
CREATE TABLE IF NOT EXISTS link_code_attempts (
    account_id uuid NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
    attempted_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS link_code_attempts_account ON link_code_attempts (account_id, attempted_at);
ALTER TABLE link_code_attempts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON link_code_attempts FROM PUBLIC;

-- Permission names: view, location (approximate or live), live_location,
-- sos, call, memories, photos, activity.
CREATE OR REPLACE FUNCTION mmdb_link_allows(p_user uuid, p_caregiver uuid, p_permission text)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT EXISTS (
        SELECT 1 FROM caregiver_links
        WHERE user_id = p_user AND caregiver_id = p_caregiver AND status = 'active'
          AND (p_permission = 'view'
               OR (p_permission = 'location' AND (share_location OR live_location))
               OR (p_permission = 'live_location' AND live_location)
               OR (p_permission = 'call' AND allow_calls)
               OR (p_permission = 'sos' AND sos_alerts)
               OR (p_permission = 'memories' AND share_memories)
               OR (p_permission = 'photos' AND share_memories AND share_photos)
               OR (p_permission = 'activity' AND show_activity))
    )
$$;

-- More than 10 wrong codes in 15 minutes blocks further attempts.
CREATE OR REPLACE FUNCTION mmdb_link_code_blocked()
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT count(*) >= 10 FROM link_code_attempts
    WHERE account_id = mmdb_actor() AND attempted_at > now() - interval '15 minutes'
$$;

CREATE OR REPLACE FUNCTION mmdb_link_code_failed()
RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp AS $$
    DELETE FROM link_code_attempts WHERE attempted_at < now() - interval '1 day';
    INSERT INTO link_code_attempts (account_id) VALUES (mmdb_actor());
$$;

-- A caregiver redeems a user's code. Pending until the user approves.
CREATE OR REPLACE FUNCTION link_invite_accept(p_invite_hash text)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE link_id uuid;
BEGIN
    IF mmdb_actor_role() IS DISTINCT FROM 'caregiver' THEN
        RAISE EXCEPTION 'only a caregiver account can accept an invitation' USING ERRCODE = '42501';
    END IF;
    IF mmdb_link_code_blocked() THEN
        RAISE EXCEPTION 'too many wrong codes' USING ERRCODE = '54000';
    END IF;
    UPDATE caregiver_links
    SET caregiver_id = mmdb_actor(), status = 'pending', accepted_at = now(),
        invite_hash = NULL, invite_expires_at = NULL, initiated_by = 'user'
    WHERE invite_hash = p_invite_hash AND status = 'invited' AND invite_expires_at > now()
      AND NOT EXISTS (SELECT 1 FROM caregiver_links other
                      WHERE other.user_id = caregiver_links.user_id
                        AND other.caregiver_id = mmdb_actor()
                        AND other.status IN ('pending', 'active'))
    RETURNING id INTO link_id;
    IF link_id IS NULL THEN PERFORM mmdb_link_code_failed(); END IF;
    RETURN link_id;
END $$;

-- ------------------------------------------------- caregiver invitations

CREATE OR REPLACE FUNCTION caregiver_invite_create(p_invite_hash text, p_lifetime_seconds integer)
RETURNS timestamptz
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE expiry timestamptz := now() + make_interval(secs => p_lifetime_seconds);
BEGIN
    IF mmdb_actor_role() IS DISTINCT FROM 'caregiver' THEN
        RAISE EXCEPTION 'only a caregiver account can create a caregiver code' USING ERRCODE = '42501';
    END IF;
    INSERT INTO caregiver_invites (caregiver_id, invite_hash, expires_at)
    VALUES (mmdb_actor(), p_invite_hash, expiry)
    ON CONFLICT (caregiver_id) DO UPDATE
        SET invite_hash = EXCLUDED.invite_hash, expires_at = EXCLUDED.expires_at, created_at = now();
    RETURN expiry;
END $$;

CREATE OR REPLACE FUNCTION caregiver_invite_cancel()
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    DELETE FROM caregiver_invites WHERE caregiver_id = mmdb_actor();
    RETURN FOUND;
END $$;

CREATE OR REPLACE FUNCTION caregiver_invite_status()
RETURNS timestamptz
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT expires_at FROM caregiver_invites
    WHERE caregiver_id = mmdb_actor() AND expires_at > now()
$$;

-- A user redeems a caregiver's code. The code is consumed in the same
-- statement (single use), and the link is only pending: the user still has
-- to approve it and choose permissions.
CREATE OR REPLACE FUNCTION caregiver_invite_redeem(p_invite_hash text)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE target uuid; link_id uuid;
BEGIN
    IF mmdb_actor_role() IS DISTINCT FROM 'user' THEN
        RAISE EXCEPTION 'only a user account can redeem a caregiver code' USING ERRCODE = '42501';
    END IF;
    IF mmdb_link_code_blocked() THEN
        RAISE EXCEPTION 'too many wrong codes' USING ERRCODE = '54000';
    END IF;
    DELETE FROM caregiver_invites
    WHERE invite_hash = p_invite_hash AND expires_at > now()
      AND caregiver_id <> mmdb_actor()
    RETURNING caregiver_id INTO target;
    IF target IS NULL THEN
        PERFORM mmdb_link_code_failed();
        RETURN NULL;
    END IF;
    SELECT id INTO link_id FROM caregiver_links
    WHERE user_id = mmdb_actor() AND caregiver_id = target AND status IN ('pending', 'active');
    IF link_id IS NOT NULL THEN RETURN link_id; END IF;
    INSERT INTO caregiver_links (user_id, caregiver_id, status, accepted_at, initiated_by)
    VALUES (mmdb_actor(), target, 'pending', now(), 'caregiver')
    RETURNING id INTO link_id;
    RETURN link_id;
END $$;

-- ------------------------------------------------- approve / permissions

CREATE OR REPLACE FUNCTION link_set_permissions(
    p_link uuid, p_share_location boolean, p_live_location boolean, p_sos boolean,
    p_calls boolean, p_memories boolean, p_photos boolean, p_activity boolean)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    UPDATE caregiver_links
    SET status = 'active', approved_at = COALESCE(approved_at, now()),
        share_location = p_share_location, live_location = p_live_location,
        sos_alerts = p_sos, allow_calls = p_calls, share_memories = p_memories,
        share_photos = p_memories AND p_photos, show_activity = p_activity
    WHERE id = p_link AND user_id = mmdb_actor() AND status IN ('pending', 'active');
    IF NOT FOUND THEN RETURN false; END IF;
    IF NOT EXISTS (SELECT 1 FROM caregiver_links
                   WHERE user_id = mmdb_actor() AND status = 'active'
                     AND (share_location OR live_location)) THEN
        DELETE FROM shared_locations WHERE user_id = mmdb_actor();
    END IF;
    RETURN true;
END $$;

-- Older clients: approve with location and calls only, alerts on.
CREATE OR REPLACE FUNCTION link_approve(p_link uuid, p_share_location boolean, p_allow_calls boolean)
RETURNS boolean
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT link_set_permissions(p_link, p_share_location, false, true, p_allow_calls, false, false, true)
$$;

-- The user rejects a pending request (the caregiver never saw anything).
CREATE OR REPLACE FUNCTION link_reject(p_link uuid)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    UPDATE caregiver_links SET status = 'revoked', revoked_at = now()
    WHERE id = p_link AND user_id = mmdb_actor() AND status = 'pending';
    RETURN FOUND;
END $$;

CREATE OR REPLACE FUNCTION link_revoke(p_link uuid)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE owner uuid;
BEGIN
    UPDATE caregiver_links SET status = 'revoked', revoked_at = now(), invite_hash = NULL
    WHERE id = p_link AND status <> 'revoked'
      AND (user_id = mmdb_actor() OR caregiver_id = mmdb_actor())
    RETURNING user_id INTO owner;
    IF owner IS NULL THEN RETURN false; END IF;
    IF NOT EXISTS (SELECT 1 FROM caregiver_links
                   WHERE user_id = owner AND status = 'active'
                     AND (share_location OR live_location)) THEN
        DELETE FROM shared_locations WHERE user_id = owner;
    END IF;
    RETURN true;
END $$;

-- Each side sees the other's name and e-mail once the code was redeemed, so
-- the user knows exactly which account is asking before approving.
DROP FUNCTION IF EXISTS links_list();
CREATE FUNCTION links_list()
RETURNS TABLE (id uuid, user_id uuid, user_name text, user_email text,
               caregiver_id uuid, caregiver_name text, caregiver_email text,
               status text, initiated_by text,
               share_location boolean, live_location boolean, sos_alerts boolean,
               allow_calls boolean, share_memories boolean, share_photos boolean,
               show_activity boolean,
               created_at timestamptz, approved_at timestamptz, invite_expires_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT l.id, l.user_id, u.display_name, u.email, l.caregiver_id, c.display_name, c.email,
           l.status, l.initiated_by,
           l.share_location, l.live_location, l.sos_alerts, l.allow_calls,
           l.share_memories, l.share_photos, l.show_activity,
           l.created_at, l.approved_at, l.invite_expires_at
    FROM caregiver_links l
    JOIN accounts u ON u.id = l.user_id
    LEFT JOIN accounts c ON c.id = l.caregiver_id
    WHERE l.status <> 'revoked'
      AND (l.user_id = mmdb_actor() OR (l.caregiver_id = mmdb_actor() AND l.status IN ('pending', 'active')))
      AND (l.status <> 'invited' OR l.invite_expires_at > now())
    ORDER BY l.created_at DESC
$$;

-- ---------------------------------------------------------------- location

CREATE OR REPLACE FUNCTION location_share(p_latitude double precision, p_longitude double precision, p_accuracy real)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM caregiver_links
                   WHERE user_id = mmdb_actor() AND status = 'active'
                     AND (share_location OR live_location)) THEN
        DELETE FROM shared_locations WHERE user_id = mmdb_actor();
        RETURN false;
    END IF;
    INSERT INTO shared_locations (user_id, latitude, longitude, accuracy_m, recorded_at)
    VALUES (mmdb_actor(), p_latitude, p_longitude, p_accuracy, now())
    ON CONFLICT (user_id) DO UPDATE
        SET latitude = EXCLUDED.latitude, longitude = EXCLUDED.longitude,
            accuracy_m = EXCLUDED.accuracy_m, recorded_at = EXCLUDED.recorded_at;
    RETURN true;
END $$;

-- Live permission: the precise position. Last-known permission only: rounded
-- to about 1 km and to the quarter hour.
CREATE OR REPLACE FUNCTION caregiver_user_location(p_user uuid)
RETURNS TABLE (latitude double precision, longitude double precision, accuracy_m real, recorded_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT CASE WHEN mmdb_link_allows(p_user, mmdb_actor(), 'live_location') THEN s.latitude
                ELSE round(s.latitude::numeric, 2)::double precision END,
           CASE WHEN mmdb_link_allows(p_user, mmdb_actor(), 'live_location') THEN s.longitude
                ELSE round(s.longitude::numeric, 2)::double precision END,
           CASE WHEN mmdb_link_allows(p_user, mmdb_actor(), 'live_location') THEN s.accuracy_m
                ELSE GREATEST(COALESCE(s.accuracy_m, 0), 1000)::real END,
           CASE WHEN mmdb_link_allows(p_user, mmdb_actor(), 'live_location') THEN s.recorded_at
                ELSE date_bin('15 minutes', s.recorded_at, TIMESTAMPTZ '2000-01-01') END
    FROM shared_locations s
    WHERE s.user_id = p_user AND mmdb_link_allows(p_user, mmdb_actor(), 'location')
$$;

-- --------------------------------------------------------------------- SOS
-- Alerts reach caregivers with the "sos" permission only.

CREATE OR REPLACE FUNCTION linked_caregivers(p_permission text)
RETURNS TABLE (caregiver_id uuid, caregiver_name text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT c.id, c.display_name FROM caregiver_links l JOIN accounts c ON c.id = l.caregiver_id
    WHERE l.user_id = mmdb_actor() AND mmdb_link_allows(l.user_id, l.caregiver_id, p_permission)
$$;

CREATE OR REPLACE FUNCTION sos_acknowledge(p_alert uuid)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    UPDATE sos_alerts SET status = 'acknowledged', acknowledged_by = mmdb_actor(), acknowledged_at = now()
    WHERE id = p_alert AND status = 'open' AND mmdb_link_allows(user_id, mmdb_actor(), 'sos');
    RETURN FOUND;
END $$;

CREATE OR REPLACE FUNCTION sos_resolve(p_alert uuid)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    UPDATE sos_alerts SET status = 'resolved', closed_at = now()
    WHERE id = p_alert AND status IN ('open', 'acknowledged')
      AND (user_id = mmdb_actor() OR mmdb_link_allows(user_id, mmdb_actor(), 'sos'));
    RETURN FOUND;
END $$;

CREATE OR REPLACE FUNCTION sos_list()
RETURNS TABLE (id uuid, user_id uuid, user_name text, kind text, status text,
               latitude double precision, longitude double precision, created_at timestamptz,
               acknowledged_by_name text, acknowledged_at timestamptz, closed_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT a.id, a.user_id, u.display_name, a.kind, a.status,
           CASE WHEN a.user_id = mmdb_actor() OR mmdb_link_allows(a.user_id, mmdb_actor(), 'location')
                THEN a.latitude END,
           CASE WHEN a.user_id = mmdb_actor() OR mmdb_link_allows(a.user_id, mmdb_actor(), 'location')
                THEN a.longitude END,
           a.created_at, k.display_name, a.acknowledged_at, a.closed_at
    FROM sos_alerts a
    JOIN accounts u ON u.id = a.user_id
    LEFT JOIN accounts k ON k.id = a.acknowledged_by
    WHERE a.created_at > now() - interval '7 days'
      AND (a.user_id = mmdb_actor() OR mmdb_link_allows(a.user_id, mmdb_actor(), 'sos'))
    ORDER BY a.created_at DESC
    LIMIT 50
$$;

-- ------------------------------------------------------------------ grants

DO $$
DECLARE fn text;
BEGIN
    FOR fn IN
        SELECT p.oid::regprocedure::text FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public' AND (p.proname LIKE 'account\_%' OR p.proname LIKE 'link\_%'
              OR p.proname LIKE 'links\_%' OR p.proname LIKE 'location\_%' OR p.proname LIKE 'sos\_%'
              OR p.proname LIKE 'caregiver\_%' OR p.proname LIKE 'linked\_%' OR p.proname LIKE 'mmdb\_%')
    LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', fn);
        EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO mmdb_app', fn);
    END LOOP;
END $$;
