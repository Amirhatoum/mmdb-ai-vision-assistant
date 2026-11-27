-- Clear reasons when a linking code does not work, and the request state a
-- caregiver can see. Additive and idempotent; run after 004.
--
-- The codes have 32^8 (about 10^12) values and wrong attempts are limited
-- per IP and per account, so telling someone that a code they typed exactly
-- has expired or was already used does not help guessing.

CREATE TABLE IF NOT EXISTS used_link_codes (
    code_hash text PRIMARY KEY,
    kind text NOT NULL CHECK (kind IN ('user', 'caregiver')),
    owner_id uuid NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
    used_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE used_link_codes DROP CONSTRAINT IF EXISTS used_link_codes_code_hash_check;
ALTER TABLE used_link_codes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON used_link_codes FROM PUBLIC;

CREATE OR REPLACE FUNCTION mmdb_remember_used_code(p_hash text, p_kind text, p_owner uuid)
RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp AS $$
    DELETE FROM used_link_codes WHERE used_at < now() - interval '7 days';
    INSERT INTO used_link_codes (code_hash, kind, owner_id) VALUES (p_hash, p_kind, p_owner)
    ON CONFLICT (code_hash) DO NOTHING;
$$;

-- A caregiver redeems a user's code (same rules as 004, plus remembering
-- the used code).
CREATE OR REPLACE FUNCTION link_invite_accept(p_invite_hash text)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE link_id uuid; owner uuid;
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
      AND user_id <> mmdb_actor()
      AND NOT EXISTS (SELECT 1 FROM caregiver_links other
                      WHERE other.user_id = caregiver_links.user_id
                        AND other.caregiver_id = mmdb_actor()
                        AND other.status IN ('pending', 'active'))
    RETURNING id, user_id INTO link_id, owner;
    IF link_id IS NULL THEN
        PERFORM mmdb_link_code_failed();
    ELSE
        PERFORM mmdb_remember_used_code(p_invite_hash, 'user', owner);
    END IF;
    RETURN link_id;
END $$;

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
    PERFORM mmdb_remember_used_code(p_invite_hash, 'caregiver', target);
    SELECT id INTO link_id FROM caregiver_links
    WHERE user_id = mmdb_actor() AND caregiver_id = target AND status IN ('pending', 'active');
    IF link_id IS NOT NULL THEN RETURN link_id; END IF;
    INSERT INTO caregiver_links (user_id, caregiver_id, status, accepted_at, initiated_by)
    VALUES (mmdb_actor(), target, 'pending', now(), 'caregiver')
    RETURNING id INTO link_id;
    RETURN link_id;
END $$;

-- Why a code that was just refused did not work, for the person who typed
-- it. p_expected is the kind of code that screen takes: 'user' (dashboard,
-- the person's phone code) or 'caregiver' (phone, a caregiver's code).
-- Returns own_code, wrong_direction, expired, used, already_linked or
-- invalid.
CREATE OR REPLACE FUNCTION link_code_problem(p_hash text, p_expected text)
RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE r record;
BEGIN
    SELECT * INTO r FROM caregiver_links WHERE invite_hash = p_hash AND status = 'invited';
    IF FOUND THEN
        IF r.user_id = mmdb_actor() THEN RETURN 'own_code'; END IF;
        IF p_expected <> 'user' THEN RETURN 'wrong_direction'; END IF;
        IF r.invite_expires_at <= now() THEN RETURN 'expired'; END IF;
        IF EXISTS (SELECT 1 FROM caregiver_links
                   WHERE user_id = r.user_id AND caregiver_id = mmdb_actor()
                     AND status IN ('pending', 'active')) THEN
            RETURN 'already_linked';
        END IF;
        RETURN 'invalid';
    END IF;
    SELECT * INTO r FROM caregiver_invites WHERE invite_hash = p_hash;
    IF FOUND THEN
        IF r.caregiver_id = mmdb_actor() THEN RETURN 'own_code'; END IF;
        IF p_expected <> 'caregiver' THEN RETURN 'wrong_direction'; END IF;
        IF r.expires_at <= now() THEN RETURN 'expired'; END IF;
        RETURN 'invalid';
    END IF;
    SELECT * INTO r FROM used_link_codes WHERE code_hash = p_hash;
    IF FOUND THEN
        IF r.owner_id = mmdb_actor() THEN RETURN 'own_code'; END IF;
        RETURN 'used';
    END IF;
    RETURN 'invalid';
END $$;

-- What became of a request, for either side of it: pending, active,
-- declined (rejected before approval) or removed (unlinked later).
CREATE OR REPLACE FUNCTION link_request_status(p_link uuid)
RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT CASE
        WHEN status = 'revoked' AND approved_at IS NULL THEN 'declined'
        WHEN status = 'revoked' THEN 'removed'
        ELSE status END
    FROM caregiver_links
    WHERE id = p_link AND (user_id = mmdb_actor() OR caregiver_id = mmdb_actor())
$$;

DO $$
DECLARE f text;
BEGIN
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'mmdb_app') THEN
        FOREACH f IN ARRAY ARRAY[
            'link_invite_accept(text)', 'caregiver_invite_redeem(text)',
            'link_code_problem(text, text)', 'link_request_status(uuid)']
        LOOP
            EXECUTE 'REVOKE ALL ON FUNCTION ' || f || ' FROM PUBLIC';
            EXECUTE 'GRANT EXECUTE ON FUNCTION ' || f || ' TO mmdb_app';
        END LOOP;
        EXECUTE 'REVOKE ALL ON FUNCTION mmdb_remember_used_code(text, text, uuid) FROM PUBLIC';
    END IF;
END $$;
