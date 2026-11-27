-- Live camera permission for a linked caregiver. Off by default. Even with
-- it on, each viewing needs the person's yes on the phone (kept in the
-- backend's memory, see backend/camera_share.go). Additive; run after 005.

ALTER TABLE caregiver_links ADD COLUMN IF NOT EXISTS share_camera boolean NOT NULL DEFAULT false;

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
               OR (p_permission = 'activity' AND show_activity)
               OR (p_permission = 'camera' AND share_camera))
    )
$$;

-- Set together with the other permissions (same transaction in the backend).
CREATE OR REPLACE FUNCTION link_set_camera(p_link uuid, p_allowed boolean)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    UPDATE caregiver_links SET share_camera = p_allowed
    WHERE id = p_link AND user_id = mmdb_actor() AND status = 'active';
    RETURN FOUND;
END $$;

DROP FUNCTION IF EXISTS links_list();
CREATE FUNCTION links_list()
RETURNS TABLE (id uuid, user_id uuid, user_name text, user_email text,
               caregiver_id uuid, caregiver_name text, caregiver_email text,
               status text, initiated_by text,
               share_location boolean, live_location boolean, sos_alerts boolean,
               allow_calls boolean, share_memories boolean, share_photos boolean,
               show_activity boolean,
               created_at timestamptz, approved_at timestamptz, invite_expires_at timestamptz,
               share_camera boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT l.id, l.user_id, u.display_name, u.email, l.caregiver_id, c.display_name, c.email,
           l.status, l.initiated_by,
           l.share_location, l.live_location, l.sos_alerts, l.allow_calls,
           l.share_memories, l.share_photos, l.show_activity,
           l.created_at, l.approved_at, l.invite_expires_at, l.share_camera
    FROM caregiver_links l
    JOIN accounts u ON u.id = l.user_id
    LEFT JOIN accounts c ON c.id = l.caregiver_id
    WHERE l.status <> 'revoked'
      AND (l.user_id = mmdb_actor() OR (l.caregiver_id = mmdb_actor() AND l.status IN ('pending', 'active')))
      AND (l.status <> 'invited' OR l.invite_expires_at > now())
    ORDER BY l.created_at DESC
$$;

DO $$
DECLARE f text;
BEGIN
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'mmdb_app') THEN
        FOREACH f IN ARRAY ARRAY[
            'mmdb_link_allows(uuid, uuid, text)', 'link_set_camera(uuid, boolean)', 'links_list()']
        LOOP
            EXECUTE 'REVOKE ALL ON FUNCTION ' || f || ' FROM PUBLIC';
            EXECUTE 'GRANT EXECUTE ON FUNCTION ' || f || ' TO mmdb_app';
        END LOOP;
    END IF;
END $$;
