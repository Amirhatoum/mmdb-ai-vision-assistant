-- Reasons for refused linking codes and the request status (005). Rolled
-- back; leaves no data:
--   docker exec -i mmdb-vision-database-1 psql -U mmdb -d mmdb < db/tests/link_code_reasons_test.sql
\set ON_ERROR_STOP on

BEGIN;

CREATE TEMP TABLE ids (name text PRIMARY KEY, id uuid);
GRANT ALL ON ids TO mmdb_app;
INSERT INTO ids SELECT 'user', account_create('why-user@example.test', repeat('h', 60), 'user', 'Rana', 'ar', '');
INSERT INTO ids SELECT 'carer', account_create('why-carer@example.test', repeat('h', 60), 'caregiver', 'Maya', 'ar', '');
INSERT INTO ids SELECT 'carer2', account_create('why-carer2@example.test', repeat('h', 60), 'caregiver', 'Omar', 'en', '');

SET LOCAL ROLE mmdb_app;

DO $$
DECLARE u uuid; c uuid; c2 uuid; link uuid; reason text;
        hu text := repeat('d', 64); hc text := repeat('e', 64); hx text := repeat('f', 64);
        hold text := repeat('9', 64);
BEGIN
    SELECT id INTO u FROM ids WHERE name = 'user';
    SELECT id INTO c FROM ids WHERE name = 'carer';
    SELECT id INTO c2 FROM ids WHERE name = 'carer2';

    BEGIN
        PERFORM count(*) FROM used_link_codes;
        RAISE EXCEPTION 'FAIL: mmdb_app read used_link_codes directly';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- Caregiver types their own code on the dashboard.
    PERFORM set_config('app.current_user_id', c::text, true);
    PERFORM caregiver_invite_create(hc, 600);
    IF link_invite_accept(hc) IS NOT NULL THEN RAISE EXCEPTION 'FAIL: own code accepted'; END IF;
    IF link_code_problem(hc, 'user') <> 'own_code' THEN RAISE EXCEPTION 'FAIL: own caregiver code'; END IF;

    -- Another caregiver's code typed on the dashboard: wrong direction.
    PERFORM set_config('app.current_user_id', c2::text, true);
    IF link_code_problem(hc, 'user') <> 'wrong_direction' THEN RAISE EXCEPTION 'FAIL: wrong direction'; END IF;

    -- User's code: own on the phone, unknown, expired, used.
    PERFORM set_config('app.current_user_id', u::text, true);
    PERFORM link_invite_create(hu, 600);
    IF link_code_problem(hu, 'caregiver') <> 'own_code' THEN RAISE EXCEPTION 'FAIL: own user code'; END IF;
    IF link_code_problem(hx, 'caregiver') <> 'invalid' THEN RAISE EXCEPTION 'FAIL: unknown code'; END IF;

    PERFORM set_config('app.current_user_id', c::text, true);
    link := link_invite_accept(hu);
    IF link IS NULL THEN RAISE EXCEPTION 'FAIL: valid code refused'; END IF;
    IF link_request_status(link) <> 'pending' THEN RAISE EXCEPTION 'FAIL: pending status'; END IF;
    PERFORM set_config('app.current_user_id', c2::text, true);
    IF link_invite_accept(hu) IS NOT NULL THEN RAISE EXCEPTION 'FAIL: reused'; END IF;
    IF link_code_problem(hu, 'user') <> 'used' THEN RAISE EXCEPTION 'FAIL: used'; END IF;
    IF link_request_status(link) IS NOT NULL THEN RAISE EXCEPTION 'FAIL: stranger saw request status'; END IF;

    PERFORM set_config('app.current_user_id', u::text, true);
    PERFORM link_reject(link);
    PERFORM set_config('app.current_user_id', c::text, true);
    IF link_request_status(link) <> 'declined' THEN RAISE EXCEPTION 'FAIL: declined status'; END IF;

    -- An expired code (created already expired: lifetime -60 s).
    PERFORM set_config('app.current_user_id', u::text, true);
    PERFORM link_invite_create(hold, -60);
    PERFORM set_config('app.current_user_id', c2::text, true);
    IF link_code_problem(hold, 'user') <> 'expired' THEN RAISE EXCEPTION 'FAIL: expired'; END IF;

    RAISE NOTICE 'PASS: own code, wrong direction, invalid, expired, used, request status';
END $$;

ROLLBACK;
