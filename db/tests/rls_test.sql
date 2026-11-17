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

INSERT INTO conversation_turns (
    id, owner_id, question, answer, language, source
) VALUES
    (
        'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
        '11111111-1111-4111-8111-111111111111',
        'What is ahead?',
        'A chair is in the center.',
        'en',
        'local:yolo'
    ),
    (
        'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
        '22222222-2222-4222-8222-222222222222',
        'Read the sign',
        'The sign says exit.',
        'en',
        'local:ocr'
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

    SELECT count(*) INTO visible_rows FROM conversation_turns;
    IF visible_rows <> 1 THEN
        RAISE EXCEPTION 'conversation RLS expected one visible row, got %', visible_rows;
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

    rejected := false;
    BEGIN
        INSERT INTO conversation_turns (
            id, owner_id, question, answer, language, source
        ) VALUES (
            'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
            '22222222-2222-4222-8222-222222222222',
            'Forbidden question',
            'Forbidden answer',
            'en',
            'test'
        );
    EXCEPTION
        WHEN insufficient_privilege THEN
            rejected := true;
    END;

    IF NOT rejected THEN
        RAISE EXCEPTION 'conversation RLS allowed an insert for another owner';
    END IF;
END
$$;

RESET ROLE;
ROLLBACK;
