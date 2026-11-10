
CREATE EXTENSION IF NOT EXISTS vector;

-- Future records must belong to an authenticated user.
-- No memory is automatically saved by this schema.

CREATE TABLE IF NOT EXISTS visual_memories (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),

    owner_id uuid NOT NULL,

    created_at timestamptz NOT NULL DEFAULT now(),

    -- Reference to an image in private object storage.
    -- Never store raw image bytes in this table.
    media_storage_key text NOT NULL UNIQUE,

    media_content_type text NOT NULL
        CHECK (
            media_content_type IN (
                'image/jpeg',
                'image/png',
                'image/webp'
            )
        ),

    -- Required metadata for privacy enforcement.
    face_redacted_at timestamptz NOT NULL,

    redaction_version text NOT NULL
        CHECK (length(redaction_version) > 0),

    object_labels text[] NOT NULL DEFAULT '{}',

    extracted_text text,

    -- Optional, consent-based GPS metadata.
    latitude double precision
        CHECK (latitude BETWEEN -90 AND 90),

    longitude double precision
        CHECK (longitude BETWEEN -180 AND 180),

    accuracy_meters double precision
        CHECK (accuracy_meters >= 0),

    -- Embedding dimension will be finalized
    -- after we select the visual embedding model.
    embedding vector,

    CONSTRAINT coordinates_together CHECK (
        (latitude IS NULL AND longitude IS NULL)
        OR
        (latitude IS NOT NULL AND longitude IS NOT NULL)
    )
);

CREATE INDEX IF NOT EXISTS visual_memories_owner_created_idx
    ON visual_memories (owner_id, created_at DESC);

-- The application connects as mmdb_app and sets app.current_user_id inside
-- every transaction after validating the caller's signed JWT. The table owner
-- is deliberately not used for application queries because owners can bypass
-- row-level security.
REVOKE ALL ON TABLE visual_memories FROM PUBLIC;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE visual_memories TO mmdb_app;

ALTER TABLE visual_memories ENABLE ROW LEVEL SECURITY;
ALTER TABLE visual_memories FORCE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS visual_memories_select_own ON visual_memories;
CREATE POLICY visual_memories_select_own
    ON visual_memories
    FOR SELECT
    TO mmdb_app
    USING (
        owner_id = NULLIF(
            current_setting('app.current_user_id', true),
            ''
        )::uuid
    );

DROP POLICY IF EXISTS visual_memories_insert_own ON visual_memories;
CREATE POLICY visual_memories_insert_own
    ON visual_memories
    FOR INSERT
    TO mmdb_app
    WITH CHECK (
        owner_id = NULLIF(
            current_setting('app.current_user_id', true),
            ''
        )::uuid
    );

DROP POLICY IF EXISTS visual_memories_update_own ON visual_memories;
CREATE POLICY visual_memories_update_own
    ON visual_memories
    FOR UPDATE
    TO mmdb_app
    USING (
        owner_id = NULLIF(
            current_setting('app.current_user_id', true),
            ''
        )::uuid
    )
    WITH CHECK (
        owner_id = NULLIF(
            current_setting('app.current_user_id', true),
            ''
        )::uuid
    );

DROP POLICY IF EXISTS visual_memories_delete_own ON visual_memories;
CREATE POLICY visual_memories_delete_own
    ON visual_memories
    FOR DELETE
    TO mmdb_app
    USING (
        owner_id = NULLIF(
            current_setting('app.current_user_id', true),
            ''
        )::uuid
    );

-- Application code must actually perform face redaction.
-- A timestamp alone cannot prove that an image was redacted.
