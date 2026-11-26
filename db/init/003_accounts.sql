-- Accounts for blind users and caregivers, caregiver links, opt-in location
-- sharing and SOS alerts.
--
-- Idempotent: safe to apply to an existing database with
--   docker exec -i mmdb-vision-database-1 psql -U mmdb -d mmdb -v ON_ERROR_STOP=1 < db/init/003_accounts.sql
-- It creates new tables only and never touches visual_memories,
-- conversation_turns or assistant_profiles.
--
-- The application role (mmdb_app) gets no direct table privileges. Every
-- operation goes through a SECURITY DEFINER function that reads the acting
-- account from app.current_user_id (set per transaction by the backend from a
-- verified token) and enforces ownership or an active caregiver link, so a
-- backend bug cannot read an unrelated account's data with a plain SELECT.


CREATE TABLE IF NOT EXISTS accounts (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    email text NOT NULL
        CHECK (email = lower(email) AND length(email) BETWEEN 3 AND 254
               AND email ~ '^[^@[:space:]]+@[^@[:space:]]+$'),
    password_hash text NOT NULL CHECK (length(password_hash) BETWEEN 20 AND 200),
    role text NOT NULL CHECK (role IN ('user', 'caregiver')),
    display_name text NOT NULL DEFAULT '' CHECK (length(display_name) <= 80),
    preferred_language text NOT NULL DEFAULT 'ar'
        CHECK (preferred_language IN ('ar', 'en')),
    recovery_hash text NOT NULL DEFAULT '' CHECK (length(recovery_hash) <= 200),
    failed_logins integer NOT NULL DEFAULT 0,
    locked_until timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    password_changed_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS accounts_email_key ON accounts (email);

CREATE TABLE IF NOT EXISTS account_sessions (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    account_id uuid NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
    client text NOT NULL CHECK (client IN ('mobile', 'dashboard')),
    created_at timestamptz NOT NULL DEFAULT now(),
    last_seen_at timestamptz NOT NULL DEFAULT now(),
    expires_at timestamptz NOT NULL,
    revoked_at timestamptz
);
CREATE INDEX IF NOT EXISTS account_sessions_account ON account_sessions (account_id);

CREATE TABLE IF NOT EXISTS caregiver_links (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
    caregiver_id uuid REFERENCES accounts (id) ON DELETE CASCADE,
    invite_hash text,
    invite_expires_at timestamptz,
    status text NOT NULL CHECK (status IN ('invited', 'pending', 'active', 'revoked')),
    share_location boolean NOT NULL DEFAULT false,
    allow_calls boolean NOT NULL DEFAULT true,
    created_at timestamptz NOT NULL DEFAULT now(),
    accepted_at timestamptz,
    approved_at timestamptz,
    revoked_at timestamptz
);
CREATE UNIQUE INDEX IF NOT EXISTS caregiver_links_invite ON caregiver_links (invite_hash)
    WHERE invite_hash IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS caregiver_links_pair ON caregiver_links (user_id, caregiver_id)
    WHERE status IN ('pending', 'active');

CREATE TABLE IF NOT EXISTS shared_locations (
    user_id uuid PRIMARY KEY REFERENCES accounts (id) ON DELETE CASCADE,
    latitude double precision NOT NULL CHECK (latitude BETWEEN -90 AND 90),
    longitude double precision NOT NULL CHECK (longitude BETWEEN -180 AND 180),
    accuracy_m real CHECK (accuracy_m IS NULL OR accuracy_m >= 0),
    recorded_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS sos_alerts (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
    kind text NOT NULL CHECK (kind IN ('manual', 'fall')),
    status text NOT NULL DEFAULT 'open'
        CHECK (status IN ('open', 'acknowledged', 'resolved', 'cancelled')),
    latitude double precision CHECK (latitude IS NULL OR latitude BETWEEN -90 AND 90),
    longitude double precision CHECK (longitude IS NULL OR longitude BETWEEN -180 AND 180),
    created_at timestamptz NOT NULL DEFAULT now(),
    acknowledged_by uuid REFERENCES accounts (id) ON DELETE SET NULL,
    acknowledged_at timestamptz,
    closed_at timestamptz
);
CREATE INDEX IF NOT EXISTS sos_alerts_user ON sos_alerts (user_id, created_at DESC);

REVOKE ALL ON accounts, account_sessions, caregiver_links, shared_locations, sos_alerts FROM PUBLIC;
REVOKE ALL ON accounts, account_sessions, caregiver_links, shared_locations, sos_alerts FROM mmdb_app;
ALTER TABLE accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE account_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE caregiver_links ENABLE ROW LEVEL SECURITY;
ALTER TABLE shared_locations ENABLE ROW LEVEL SECURITY;
ALTER TABLE sos_alerts ENABLE ROW LEVEL SECURITY;

-- ---------------------------------------------------------------- helpers

CREATE OR REPLACE FUNCTION mmdb_actor() RETURNS uuid
LANGUAGE sql STABLE AS $$
    SELECT NULLIF(current_setting('app.current_user_id', true), '')::uuid
$$;

CREATE OR REPLACE FUNCTION mmdb_actor_role() RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT role FROM accounts WHERE id = mmdb_actor()
$$;

-- True when caregiver has an active link to user (and the optional permission).
CREATE OR REPLACE FUNCTION mmdb_link_allows(p_user uuid, p_caregiver uuid, p_permission text)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT EXISTS (
        SELECT 1 FROM caregiver_links
        WHERE user_id = p_user AND caregiver_id = p_caregiver AND status = 'active'
          AND (p_permission = 'view'
               OR (p_permission = 'location' AND share_location)
               OR (p_permission = 'call' AND allow_calls))
    )
$$;

-- ------------------------------------------------------- accounts / login

CREATE OR REPLACE FUNCTION account_create(
    p_email text, p_hash text, p_role text, p_name text, p_language text, p_recovery_hash text
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE new_id uuid;
BEGIN
    INSERT INTO accounts (email, password_hash, role, display_name, preferred_language, recovery_hash)
    VALUES (lower(trim(p_email)), p_hash, p_role, trim(p_name), p_language, p_recovery_hash)
    RETURNING id INTO new_id;
    RETURN new_id;
END $$;

CREATE OR REPLACE FUNCTION account_login_lookup(p_email text)
RETURNS TABLE (id uuid, password_hash text, role text, locked_until timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT a.id, a.password_hash, a.role, a.locked_until
    FROM accounts a WHERE a.email = lower(trim(p_email))
$$;

-- Five failures lock the account for 15 minutes.
CREATE OR REPLACE FUNCTION account_login_result(p_account uuid, p_success boolean)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    IF p_success THEN
        UPDATE accounts SET failed_logins = 0, locked_until = NULL WHERE id = p_account;
    ELSE
        UPDATE accounts
        SET failed_logins = failed_logins + 1,
            locked_until = CASE WHEN failed_logins + 1 >= 5
                                THEN now() + interval '15 minutes' ELSE locked_until END
        WHERE id = p_account;
        UPDATE accounts SET failed_logins = 0
        WHERE id = p_account AND locked_until IS NOT NULL AND failed_logins >= 5;
    END IF;
END $$;

CREATE OR REPLACE FUNCTION account_session_create(p_account uuid, p_client text, p_lifetime_seconds integer)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE sid uuid;
BEGIN
    INSERT INTO account_sessions (account_id, client, expires_at)
    VALUES (p_account, p_client, now() + make_interval(secs => p_lifetime_seconds))
    RETURNING id INTO sid;
    RETURN sid;
END $$;

-- Valid when not revoked, not expired, and created after the last password change.
CREATE OR REPLACE FUNCTION account_session_check(p_session uuid, p_account uuid)
RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE found_role text;
BEGIN
    UPDATE account_sessions s SET last_seen_at = now()
    FROM accounts a
    WHERE s.id = p_session AND s.account_id = p_account AND a.id = s.account_id
      AND s.revoked_at IS NULL AND s.expires_at > now()
      AND s.created_at >= a.password_changed_at - interval '1 second'
    RETURNING a.role INTO found_role;
    RETURN found_role;
END $$;

CREATE OR REPLACE FUNCTION account_session_revoke(p_session uuid)
RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp AS $$
    UPDATE account_sessions SET revoked_at = now()
    WHERE id = p_session AND account_id = mmdb_actor() AND revoked_at IS NULL
$$;

CREATE OR REPLACE FUNCTION account_sessions_list()
RETURNS TABLE (id uuid, client text, created_at timestamptz, last_seen_at timestamptz, expires_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT s.id, s.client, s.created_at, s.last_seen_at, s.expires_at
    FROM account_sessions s
    WHERE s.account_id = mmdb_actor() AND s.revoked_at IS NULL AND s.expires_at > now()
    ORDER BY s.last_seen_at DESC
$$;

CREATE OR REPLACE FUNCTION account_get()
RETURNS TABLE (id uuid, email text, role text, display_name text, preferred_language text, created_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT a.id, a.email, a.role, a.display_name, a.preferred_language, a.created_at
    FROM accounts a WHERE a.id = mmdb_actor()
$$;

CREATE OR REPLACE FUNCTION account_update(p_name text, p_language text)
RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp AS $$
    UPDATE accounts SET display_name = trim(p_name), preferred_language = p_language, updated_at = now()
    WHERE id = mmdb_actor()
$$;

CREATE OR REPLACE FUNCTION account_password_hash()
RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT password_hash FROM accounts WHERE id = mmdb_actor()
$$;

-- Changing the password ends every other session (tokens issued before the
-- change stop validating); the caller then issues a fresh session.
CREATE OR REPLACE FUNCTION account_password_set(p_hash text)
RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp AS $$
    UPDATE account_sessions SET revoked_at = now()
    WHERE account_id = mmdb_actor() AND revoked_at IS NULL;
    UPDATE accounts SET password_hash = p_hash, password_changed_at = now(), updated_at = now(),
                        failed_logins = 0, locked_until = NULL
    WHERE id = mmdb_actor();
$$;

CREATE OR REPLACE FUNCTION account_recovery_set(p_recovery_hash text)
RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp AS $$
    UPDATE accounts SET recovery_hash = p_recovery_hash, updated_at = now() WHERE id = mmdb_actor()
$$;

CREATE OR REPLACE FUNCTION account_recovery_lookup(p_email text)
RETURNS TABLE (id uuid, recovery_hash text, locked_until timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT a.id, a.recovery_hash, a.locked_until FROM accounts a WHERE a.email = lower(trim(p_email))
$$;

-- Used once a recovery code has been verified: new password, new recovery
-- code (the old one is single-use), and every session ends.
CREATE OR REPLACE FUNCTION account_recovery_reset(p_account uuid, p_hash text, p_recovery_hash text)
RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp AS $$
    UPDATE account_sessions SET revoked_at = now() WHERE account_id = p_account AND revoked_at IS NULL;
    UPDATE accounts SET password_hash = p_hash, recovery_hash = p_recovery_hash,
                        password_changed_at = now(), updated_at = now(),
                        failed_logins = 0, locked_until = NULL
    WHERE id = p_account;
$$;

-- ------------------------------------------------------------ caregiver links

-- A blind user creates a short-lived invitation code to hand to a caregiver.
CREATE OR REPLACE FUNCTION link_invite_create(p_invite_hash text, p_lifetime_seconds integer)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE new_id uuid;
BEGIN
    IF mmdb_actor_role() IS DISTINCT FROM 'user' THEN
        RAISE EXCEPTION 'only a user account can invite a caregiver' USING ERRCODE = '42501';
    END IF;
    -- Unused invitations from this user are replaced.
    DELETE FROM caregiver_links WHERE user_id = mmdb_actor() AND status = 'invited';
    INSERT INTO caregiver_links (user_id, invite_hash, invite_expires_at, status)
    VALUES (mmdb_actor(), p_invite_hash, now() + make_interval(secs => p_lifetime_seconds), 'invited')
    RETURNING id INTO new_id;
    RETURN new_id;
END $$;

-- A caregiver redeems the code. The link stays pending until the user approves.
CREATE OR REPLACE FUNCTION link_invite_accept(p_invite_hash text)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE link_id uuid;
BEGIN
    IF mmdb_actor_role() IS DISTINCT FROM 'caregiver' THEN
        RAISE EXCEPTION 'only a caregiver account can accept an invitation' USING ERRCODE = '42501';
    END IF;
    UPDATE caregiver_links
    SET caregiver_id = mmdb_actor(), status = 'pending', accepted_at = now(),
        invite_hash = NULL, invite_expires_at = NULL
    WHERE invite_hash = p_invite_hash AND status = 'invited' AND invite_expires_at > now()
      AND NOT EXISTS (SELECT 1 FROM caregiver_links other
                      WHERE other.user_id = caregiver_links.user_id
                        AND other.caregiver_id = mmdb_actor()
                        AND other.status IN ('pending', 'active'))
    RETURNING id INTO link_id;
    RETURN link_id;
END $$;

CREATE OR REPLACE FUNCTION link_approve(p_link uuid, p_share_location boolean, p_allow_calls boolean)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    UPDATE caregiver_links
    SET status = 'active', approved_at = COALESCE(approved_at, now()),
        share_location = p_share_location, allow_calls = p_allow_calls
    WHERE id = p_link AND user_id = mmdb_actor() AND status IN ('pending', 'active');
    IF NOT FOUND THEN RETURN false; END IF;
    IF NOT EXISTS (SELECT 1 FROM caregiver_links
                   WHERE user_id = mmdb_actor() AND status = 'active' AND share_location) THEN
        DELETE FROM shared_locations WHERE user_id = mmdb_actor();
    END IF;
    RETURN true;
END $$;

-- Either side can end a link at any time.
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
                   WHERE user_id = owner AND status = 'active' AND share_location) THEN
        DELETE FROM shared_locations WHERE user_id = owner;
    END IF;
    RETURN true;
END $$;

CREATE OR REPLACE FUNCTION links_list()
RETURNS TABLE (id uuid, user_id uuid, user_name text, caregiver_id uuid, caregiver_name text,
               status text, share_location boolean, allow_calls boolean,
               created_at timestamptz, approved_at timestamptz, invite_expires_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT l.id, l.user_id, u.display_name, l.caregiver_id, c.display_name,
           l.status, l.share_location, l.allow_calls, l.created_at, l.approved_at, l.invite_expires_at
    FROM caregiver_links l
    JOIN accounts u ON u.id = l.user_id
    LEFT JOIN accounts c ON c.id = l.caregiver_id
    WHERE l.status <> 'revoked'
      AND (l.user_id = mmdb_actor() OR (l.caregiver_id = mmdb_actor() AND l.status IN ('pending', 'active')))
      AND (l.status <> 'invited' OR l.invite_expires_at > now())
    ORDER BY l.created_at DESC
$$;

CREATE OR REPLACE FUNCTION caregiver_link_allows(p_user uuid, p_permission text)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT mmdb_link_allows(p_user, mmdb_actor(), p_permission)
$$;

-- Caregivers allowed to receive the acting user's alerts or calls.
CREATE OR REPLACE FUNCTION linked_caregivers(p_permission text)
RETURNS TABLE (caregiver_id uuid, caregiver_name text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT c.id, c.display_name FROM caregiver_links l JOIN accounts c ON c.id = l.caregiver_id
    WHERE l.user_id = mmdb_actor() AND mmdb_link_allows(l.user_id, l.caregiver_id, p_permission)
$$;

-- ---------------------------------------------------------------- location

-- Stored only while at least one active link shares location; otherwise the
-- update is dropped and any stale row removed.
CREATE OR REPLACE FUNCTION location_share(p_latitude double precision, p_longitude double precision, p_accuracy real)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM caregiver_links
                   WHERE user_id = mmdb_actor() AND status = 'active' AND share_location) THEN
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

CREATE OR REPLACE FUNCTION location_stop_sharing()
RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp AS $$
    DELETE FROM shared_locations WHERE user_id = mmdb_actor()
$$;

CREATE OR REPLACE FUNCTION caregiver_user_location(p_user uuid)
RETURNS TABLE (latitude double precision, longitude double precision, accuracy_m real, recorded_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT s.latitude, s.longitude, s.accuracy_m, s.recorded_at FROM shared_locations s
    WHERE s.user_id = p_user AND mmdb_link_allows(p_user, mmdb_actor(), 'location')
$$;

-- --------------------------------------------------------------------- SOS

CREATE OR REPLACE FUNCTION sos_create(p_kind text, p_latitude double precision, p_longitude double precision)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE new_id uuid;
BEGIN
    IF mmdb_actor_role() IS DISTINCT FROM 'user' THEN
        RAISE EXCEPTION 'only a user account can raise SOS' USING ERRCODE = '42501';
    END IF;
    INSERT INTO sos_alerts (user_id, kind, latitude, longitude)
    VALUES (mmdb_actor(), p_kind, p_latitude, p_longitude)
    RETURNING id INTO new_id;
    RETURN new_id;
END $$;

CREATE OR REPLACE FUNCTION sos_cancel(p_alert uuid)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    UPDATE sos_alerts SET status = 'cancelled', closed_at = now()
    WHERE id = p_alert AND user_id = mmdb_actor() AND status IN ('open', 'acknowledged');
    RETURN FOUND;
END $$;

CREATE OR REPLACE FUNCTION sos_acknowledge(p_alert uuid)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    UPDATE sos_alerts SET status = 'acknowledged', acknowledged_by = mmdb_actor(), acknowledged_at = now()
    WHERE id = p_alert AND status = 'open' AND mmdb_link_allows(user_id, mmdb_actor(), 'view');
    RETURN FOUND;
END $$;

CREATE OR REPLACE FUNCTION sos_resolve(p_alert uuid)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    UPDATE sos_alerts SET status = 'resolved', closed_at = now()
    WHERE id = p_alert AND status IN ('open', 'acknowledged')
      AND (user_id = mmdb_actor() OR mmdb_link_allows(user_id, mmdb_actor(), 'view'));
    RETURN FOUND;
END $$;

-- The user's own alerts, or a caregiver's linked users' alerts (last 7 days).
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
      AND (a.user_id = mmdb_actor() OR mmdb_link_allows(a.user_id, mmdb_actor(), 'view'))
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
