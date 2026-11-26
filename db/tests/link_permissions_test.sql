-- Caregiver-issued codes (reverse linking), reject, per-permission access,
-- code guessing limit. Rolled back; leaves no data:
--   docker exec -i mmdb-vision-database-1 psql -U mmdb -d mmdb < db/tests/link_permissions_test.sql
\set ON_ERROR_STOP on

BEGIN;

CREATE TEMP TABLE ids (name text PRIMARY KEY, id uuid);
GRANT ALL ON ids TO mmdb_app;
INSERT INTO ids SELECT 'user', account_create('perm-user@example.test', repeat('h', 60), 'user', 'Rana', 'ar', '');
INSERT INTO ids SELECT 'user2', account_create('perm-user2@example.test', repeat('h', 60), 'user', 'Sami', 'ar', '');
INSERT INTO ids SELECT 'carer', account_create('perm-carer@example.test', repeat('h', 60), 'caregiver', 'Maya', 'ar', '');
INSERT INTO ids SELECT 'carer2', account_create('perm-carer2@example.test', repeat('h', 60), 'caregiver', 'Omar', 'en', '');

SET LOCAL ROLE mmdb_app;

DO $$
DECLARE u uuid; u2 uuid; c uuid; c2 uuid; link uuid; again uuid; n integer; lat double precision;
        loc record; i integer;
        h1 text := repeat('a', 64); h2 text := repeat('b', 64); h3 text := repeat('c', 64);
BEGIN
    SELECT id INTO u FROM ids WHERE name = 'user';
    SELECT id INTO u2 FROM ids WHERE name = 'user2';
    SELECT id INTO c FROM ids WHERE name = 'carer';
    SELECT id INTO c2 FROM ids WHERE name = 'carer2';

    BEGIN
        PERFORM count(*) FROM caregiver_invites;
        RAISE EXCEPTION 'FAIL: mmdb_app read caregiver_invites directly';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- Only caregivers create caregiver codes; only users redeem them.
    PERFORM set_config('app.current_user_id', u::text, true);
    BEGIN
        PERFORM caregiver_invite_create(h1, 600);
        RAISE EXCEPTION 'FAIL: user created a caregiver code';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    PERFORM set_config('app.current_user_id', c::text, true);
    PERFORM caregiver_invite_create(h1, 600);
    IF caregiver_invite_status() IS NULL THEN RAISE EXCEPTION 'FAIL: code status missing'; END IF;
    BEGIN
        PERFORM caregiver_invite_redeem(h1);
        RAISE EXCEPTION 'FAIL: caregiver redeemed a caregiver code';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- User redeems: pending, nothing visible to the caregiver yet.
    PERFORM set_config('app.current_user_id', u::text, true);
    link := caregiver_invite_redeem(h1);
    IF link IS NULL THEN RAISE EXCEPTION 'FAIL: valid caregiver code rejected'; END IF;
    SELECT count(*) INTO n FROM links_list() l
    WHERE l.id = link AND l.status = 'pending' AND l.initiated_by = 'caregiver'
      AND l.caregiver_email = 'perm-carer@example.test';
    IF n <> 1 THEN RAISE EXCEPTION 'FAIL: pending link with caregiver identity not listed'; END IF;

    -- Single use: second user cannot redeem the same code.
    PERFORM set_config('app.current_user_id', u2::text, true);
    IF caregiver_invite_redeem(h1) IS NOT NULL THEN RAISE EXCEPTION 'FAIL: code reused'; END IF;

    PERFORM set_config('app.current_user_id', c::text, true);
    IF caregiver_link_allows(u, 'view') THEN RAISE EXCEPTION 'FAIL: pending link grants access'; END IF;

    -- Approve with nothing but SOS: minimum by default.
    PERFORM set_config('app.current_user_id', u::text, true);
    IF NOT link_set_permissions(link, false, false, true, false, false, false, false) THEN
        RAISE EXCEPTION 'FAIL: approve failed';
    END IF;
    IF location_share(33.89123, 35.50123, 5) THEN RAISE EXCEPTION 'FAIL: location stored without permission'; END IF;
    PERFORM set_config('app.current_user_id', c::text, true);
    IF NOT caregiver_link_allows(u, 'sos') THEN RAISE EXCEPTION 'FAIL: sos permission missing'; END IF;
    IF caregiver_link_allows(u, 'call') OR caregiver_link_allows(u, 'memories')
       OR caregiver_link_allows(u, 'photos') OR caregiver_link_allows(u, 'activity')
       OR caregiver_link_allows(u, 'location') THEN
        RAISE EXCEPTION 'FAIL: permission granted that the user did not choose';
    END IF;

    -- Last-known location is approximate; live is precise.
    PERFORM set_config('app.current_user_id', u::text, true);
    PERFORM link_set_permissions(link, true, false, true, false, false, true, false);
    IF NOT location_share(33.89123, 35.50123, 5) THEN RAISE EXCEPTION 'FAIL: location not stored'; END IF;
    PERFORM set_config('app.current_user_id', c::text, true);
    SELECT * INTO loc FROM caregiver_user_location(u);
    IF loc.latitude IS DISTINCT FROM 33.89 OR loc.accuracy_m < 1000 THEN
        RAISE EXCEPTION 'FAIL: last-known location not approximate (%)', loc.latitude;
    END IF;
    -- Photos without memories is not possible.
    IF caregiver_link_allows(u, 'photos') THEN RAISE EXCEPTION 'FAIL: photos without memories'; END IF;
    PERFORM set_config('app.current_user_id', u::text, true);
    PERFORM link_set_permissions(link, false, true, true, true, true, true, true);
    PERFORM set_config('app.current_user_id', c::text, true);
    SELECT latitude INTO lat FROM caregiver_user_location(u);
    IF lat IS DISTINCT FROM 33.89123 THEN RAISE EXCEPTION 'FAIL: live location not precise'; END IF;
    IF NOT caregiver_link_allows(u, 'photos') THEN RAISE EXCEPTION 'FAIL: photos permission missing'; END IF;

    -- Another caregiver sees nothing.
    PERFORM set_config('app.current_user_id', c2::text, true);
    SELECT count(*) INTO n FROM caregiver_user_location(u);
    IF n <> 0 OR caregiver_link_allows(u, 'view') THEN RAISE EXCEPTION 'FAIL: stranger has access'; END IF;

    -- Revoking location removes it immediately.
    PERFORM set_config('app.current_user_id', u::text, true);
    PERFORM link_set_permissions(link, false, false, true, false, false, false, false);
    PERFORM set_config('app.current_user_id', c::text, true);
    SELECT count(*) INTO n FROM caregiver_user_location(u);
    IF n <> 0 THEN RAISE EXCEPTION 'FAIL: location visible after revoking it'; END IF;

    -- Same caregiver code again for an existing link returns that link.
    PERFORM caregiver_invite_create(h2, 600);
    PERFORM set_config('app.current_user_id', u::text, true);
    again := caregiver_invite_redeem(h2);
    IF again IS DISTINCT FROM link THEN RAISE EXCEPTION 'FAIL: duplicate link created'; END IF;

    -- Reject: user2 redeems carer2's code then rejects.
    PERFORM set_config('app.current_user_id', c2::text, true);
    PERFORM caregiver_invite_create(h3, 600);
    PERFORM caregiver_invite_cancel();
    PERFORM set_config('app.current_user_id', u2::text, true);
    IF caregiver_invite_redeem(h3) IS NOT NULL THEN RAISE EXCEPTION 'FAIL: cancelled code worked'; END IF;
    PERFORM set_config('app.current_user_id', c2::text, true);
    PERFORM caregiver_invite_create(h3, 600);
    PERFORM set_config('app.current_user_id', u2::text, true);
    link := caregiver_invite_redeem(h3);
    IF NOT link_reject(link) THEN RAISE EXCEPTION 'FAIL: reject failed'; END IF;
    PERFORM set_config('app.current_user_id', c2::text, true);
    SELECT count(*) INTO n FROM links_list() l WHERE l.id = link;
    IF n <> 0 THEN RAISE EXCEPTION 'FAIL: rejected link still listed for caregiver'; END IF;

    -- Expired code.
    PERFORM caregiver_invite_create(repeat('d', 64), -1);
    PERFORM set_config('app.current_user_id', u2::text, true);
    IF caregiver_invite_redeem(repeat('d', 64)) IS NOT NULL THEN RAISE EXCEPTION 'FAIL: expired code worked'; END IF;

    -- Guessing: after 10 wrong codes in 15 minutes (3 above + 7 here),
    -- further tries are refused.
    FOR i IN 1..7 LOOP
        PERFORM caregiver_invite_redeem(repeat('e', 63) || i::text);
    END LOOP;
    BEGIN
        PERFORM caregiver_invite_redeem(repeat('f', 64));
        RAISE EXCEPTION 'FAIL: guessing not limited';
    EXCEPTION WHEN program_limit_exceeded THEN NULL;
    END;

    RAISE NOTICE 'PASS: reverse codes, reject, permissions, approximate location, guessing limit';
END $$;

ROLLBACK;
