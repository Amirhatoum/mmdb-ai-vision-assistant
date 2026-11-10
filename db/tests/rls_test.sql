\set ON_ERROR_STOP on

BEGIN;

INSERT INTO visual_memories (
    owner_id,
    media_storage_key,
    media_content_type,
    face_redacted_at,
    redaction_version
) VALUES
    (
        '11111111-1111-4111-8111-111111111111',
        'rls-test/owner-one.jpg',
        'image/jpeg',
        now(),
        'test-v1'
    ),
    (
        '22222222-2222-4222-8222-222222222222',
        'rls-test/owner-two.jpg',
        'image/jpeg',
        now(),
        'test-v1'
    );

SET ROLE mmdb_app;
SELECT set_config(
    'app.current_user_id',
    '11111111-1111-4111-8111-111111111111',
    true
);

DO $$
DECLARE
    visible_rows integer;
    rejected boolean := false;
BEGIN
    SELECT count(*) INTO visible_rows FROM visual_memories;
    IF visible_rows <> 1 THEN
        RAISE EXCEPTION 'RLS expected one visible row, got %', visible_rows;
    END IF;

    BEGIN
        INSERT INTO visual_memories (
            owner_id,
            media_storage_key,
            media_content_type,
            face_redacted_at,
            redaction_version
        ) VALUES (
            '22222222-2222-4222-8222-222222222222',
            'rls-test/forbidden.jpg',
            'image/jpeg',
            now(),
            'test-v1'
        );
    EXCEPTION
        WHEN insufficient_privilege THEN
            rejected := true;
    END;

    IF NOT rejected THEN
        RAISE EXCEPTION 'RLS allowed an insert for another owner';
    END IF;
END
$$;

RESET ROLE;
ROLLBACK;
