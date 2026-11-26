-- Account, caregiver-link, location and SOS isolation checks.
-- Runs in one transaction that is rolled back, so it leaves no data:
--   docker exec -i mmdb-vision-database-1 psql -U mmdb -d mmdb < db/tests/accounts_test.sql
\set ON_ERROR_STOP on

BEGIN;

CREATE TEMP TABLE ids (name text PRIMARY KEY, id uuid);
GRANT ALL ON ids TO mmdb_app;
INSERT INTO ids SELECT 'user', account_create('test-user@example.test', repeat('h', 60), 'user', 'Rana', 'ar', '');
INSERT INTO ids SELECT 'other', account_create('test-other@example.test', repeat('h', 60), 'user', 'Sami', 'ar', '');
INSERT INTO ids SELECT 'carer', account_create('test-carer@example.test', repeat('h', 60), 'caregiver', 'Ameer', 'ar', '');
INSERT INTO ids SELECT 'stranger', account_create('test-stranger@example.test', repeat('h', 60), 'caregiver', 'X', 'en', '');

SET LOCAL ROLE mmdb_app;

DO $$
DECLARE u uuid; o uuid; c uuid; s uuid; link uuid; alert uuid; n integer; ok boolean;
BEGIN
    SELECT id INTO u FROM ids WHERE name = 'user';
    SELECT id INTO o FROM ids WHERE name = 'other';
    SELECT id INTO c FROM ids WHERE name = 'carer';
    SELECT id INTO s FROM ids WHERE name = 'stranger';

    -- The application role cannot read account tables directly.
    BEGIN
        PERFORM count(*) FROM accounts;
        RAISE EXCEPTION 'FAIL: mmdb_app read accounts directly';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- Duplicate e-mail (any case) is rejected.
    BEGIN
        PERFORM account_create('TEST-USER@example.test', repeat('h', 60), 'user', '', 'ar', '');
        RAISE EXCEPTION 'FAIL: duplicate email accepted';
    EXCEPTION WHEN unique_violation THEN NULL;
    END;

    -- Caregivers cannot create invitations; users cannot accept them.
    PERFORM set_config('app.current_user_id', c::text, true);
    BEGIN
        PERFORM link_invite_create('carer-invite', 600);
        RAISE EXCEPTION 'FAIL: caregiver created an invitation';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    PERFORM set_config('app.current_user_id', u::text, true);
    PERFORM link_invite_create('invite-hash-1', 600);
    BEGIN
        PERFORM link_invite_accept('invite-hash-1');
        RAISE EXCEPTION 'FAIL: user accepted an invitation';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- Location is dropped while nobody is allowed to see it.
    IF location_share(33.9, 35.5, 10) THEN RAISE EXCEPTION 'FAIL: location stored without a sharing link'; END IF;

    -- Wrong or expired code does nothing.
    PERFORM set_config('app.current_user_id', c::text, true);
    IF link_invite_accept('wrong-hash') IS NOT NULL THEN RAISE EXCEPTION 'FAIL: wrong code accepted'; END IF;
    link := link_invite_accept('invite-hash-1');
    IF link IS NULL THEN RAISE EXCEPTION 'FAIL: valid code rejected'; END IF;
    -- A used code cannot be redeemed again (e.g. by a stranger).
    PERFORM set_config('app.current_user_id', s::text, true);
    IF link_invite_accept('invite-hash-1') IS NOT NULL THEN RAISE EXCEPTION 'FAIL: code reused'; END IF;

    -- Pending is not access.
    PERFORM set_config('app.current_user_id', c::text, true);
    IF caregiver_link_allows(u, 'view') THEN RAISE EXCEPTION 'FAIL: pending link grants access'; END IF;

    -- Only the user can approve, and only their own link.
    PERFORM set_config('app.current_user_id', o::text, true);
    IF link_approve(link, true, true) THEN RAISE EXCEPTION 'FAIL: another user approved the link'; END IF;
    PERFORM set_config('app.current_user_id', c::text, true);
    IF link_approve(link, true, true) THEN RAISE EXCEPTION 'FAIL: caregiver approved own link'; END IF;
    PERFORM set_config('app.current_user_id', u::text, true);
    IF NOT link_approve(link, false, true) THEN RAISE EXCEPTION 'FAIL: user could not approve'; END IF;

    -- Approved without location: view yes, location no.
    IF location_share(33.9, 35.5, 10) THEN RAISE EXCEPTION 'FAIL: location stored without permission'; END IF;
    PERFORM set_config('app.current_user_id', c::text, true);
    IF NOT caregiver_link_allows(u, 'view') THEN RAISE EXCEPTION 'FAIL: active link denies view'; END IF;
    SELECT count(*) INTO n FROM caregiver_user_location(u);
    IF n <> 0 THEN RAISE EXCEPTION 'FAIL: location visible without permission'; END IF;

    -- Location sharing on.
    PERFORM set_config('app.current_user_id', u::text, true);
    PERFORM link_approve(link, true, true);
    IF NOT location_share(33.9, 35.5, 10) THEN RAISE EXCEPTION 'FAIL: location not stored'; END IF;
    PERFORM set_config('app.current_user_id', c::text, true);
    SELECT count(*) INTO n FROM caregiver_user_location(u);
    IF n <> 1 THEN RAISE EXCEPTION 'FAIL: linked caregiver cannot see location'; END IF;

    -- A stranger caregiver sees nothing.
    PERFORM set_config('app.current_user_id', s::text, true);
    SELECT count(*) INTO n FROM caregiver_user_location(u);
    IF n <> 0 THEN RAISE EXCEPTION 'FAIL: stranger sees location'; END IF;
    SELECT count(*) INTO n FROM links_list();
    IF n <> 0 THEN RAISE EXCEPTION 'FAIL: stranger sees links'; END IF;

    -- SOS: user raises, linked caregiver sees and acknowledges, stranger cannot.
    PERFORM set_config('app.current_user_id', u::text, true);
    alert := sos_create('manual', 33.9, 35.5);
    PERFORM set_config('app.current_user_id', s::text, true);
    SELECT count(*) INTO n FROM sos_list();
    IF n <> 0 THEN RAISE EXCEPTION 'FAIL: stranger sees SOS'; END IF;
    IF sos_acknowledge(alert) THEN RAISE EXCEPTION 'FAIL: stranger acknowledged SOS'; END IF;
    PERFORM set_config('app.current_user_id', o::text, true);
    IF sos_cancel(alert) THEN RAISE EXCEPTION 'FAIL: another user cancelled SOS'; END IF;
    PERFORM set_config('app.current_user_id', c::text, true);
    SELECT count(*) INTO n FROM sos_list();
    IF n <> 1 THEN RAISE EXCEPTION 'FAIL: caregiver does not see SOS'; END IF;
    IF NOT sos_acknowledge(alert) THEN RAISE EXCEPTION 'FAIL: caregiver could not acknowledge'; END IF;

    -- Revocation by the user removes access and the stored location at once.
    PERFORM set_config('app.current_user_id', u::text, true);
    IF NOT link_revoke(link) THEN RAISE EXCEPTION 'FAIL: user could not revoke'; END IF;
    PERFORM set_config('app.current_user_id', c::text, true);
    IF caregiver_link_allows(u, 'view') THEN RAISE EXCEPTION 'FAIL: revoked link still grants access'; END IF;
    SELECT count(*) INTO n FROM sos_list();
    IF n <> 0 THEN RAISE EXCEPTION 'FAIL: revoked caregiver still sees SOS'; END IF;
    PERFORM set_config('app.current_user_id', u::text, true);
    IF location_share(33.9, 35.5, 10) THEN RAISE EXCEPTION 'FAIL: location kept after revoke'; END IF;

    -- Sessions: a password change ends existing sessions.
    PERFORM set_config('app.current_user_id', u::text, true);
    link := account_session_create(u, 'mobile', 3600);
    IF account_session_check(link, u) IS DISTINCT FROM 'user' THEN RAISE EXCEPTION 'FAIL: fresh session invalid'; END IF;
    IF account_session_check(link, o) IS NOT NULL THEN RAISE EXCEPTION 'FAIL: session valid for another account'; END IF;
    PERFORM account_password_set(repeat('n', 60));
    IF account_session_check(link, u) IS NOT NULL THEN RAISE EXCEPTION 'FAIL: session survived password change'; END IF;

    -- Lockout after five failures.
    FOR n IN 1..5 LOOP PERFORM account_login_result(o, false); END LOOP;
    SELECT locked_until IS NOT NULL INTO ok FROM account_login_lookup('test-other@example.test');
    IF NOT ok THEN RAISE EXCEPTION 'FAIL: no lockout after five failures'; END IF;

    RAISE NOTICE 'PASS: accounts, links, location, SOS, sessions, lockout';
END $$;

ROLLBACK;
