
CREATE EXTENSION IF NOT EXISTS vector;

-- Future records must belong to an authenticated user. Searchable observation
-- metadata is the privacy-preserving default; image references are optional.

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

    location_acquired_at timestamptz,

    location_status text NOT NULL DEFAULT 'not_requested',

    -- Embedding dimension will be finalized
    -- after we select the visual embedding model.
    embedding vector,

    CONSTRAINT coordinates_together CHECK (
        (latitude IS NULL AND longitude IS NULL)
        OR
        (latitude IS NOT NULL AND longitude IS NOT NULL)
    )
);

-- Migrate the original image-required scaffold to metadata-first observations.
-- Existing image rows remain valid and continue to require redaction metadata.
ALTER TABLE visual_memories
    ALTER COLUMN media_storage_key DROP NOT NULL,
    ALTER COLUMN media_content_type DROP NOT NULL,
    ALTER COLUMN face_redacted_at DROP NOT NULL,
    ALTER COLUMN redaction_version DROP NOT NULL;

ALTER TABLE visual_memories
    ADD COLUMN IF NOT EXISTS summary text NOT NULL DEFAULT '',
    ADD COLUMN IF NOT EXISTS scene_description text,
    ADD COLUMN IF NOT EXISTS source text NOT NULL DEFAULT 'legacy',
    ADD COLUMN IF NOT EXISTS observation_hash text,
    ADD COLUMN IF NOT EXISTS embedding_model text,
    ADD COLUMN IF NOT EXISTS location_acquired_at timestamptz,
    ADD COLUMN IF NOT EXISTS location_status text NOT NULL DEFAULT 'not_requested',
    ADD COLUMN IF NOT EXISTS expires_at timestamptz NOT NULL
        DEFAULT (now() + interval '30 days');

-- Preserve any coordinates written by an older deployment without claiming
-- that their missing acquisition timestamp is verified.
UPDATE visual_memories
SET location_status = 'legacy_unverified'
WHERE location_status = 'not_requested'
  AND latitude IS NOT NULL
  AND longitude IS NOT NULL;

ALTER TABLE visual_memories
    DROP CONSTRAINT IF EXISTS visual_memories_location_consistent;
ALTER TABLE visual_memories
    ADD CONSTRAINT visual_memories_location_consistent CHECK (
        (
            location_status = 'available'
            AND latitude IS NOT NULL
            AND longitude IS NOT NULL
            AND location_acquired_at IS NOT NULL
        )
        OR
        (
            location_status = 'legacy_unverified'
            AND latitude IS NOT NULL
            AND longitude IS NOT NULL
            AND location_acquired_at IS NULL
        )
        OR
        (
            location_status IN ('not_requested', 'unavailable', 'deleted')
            AND latitude IS NULL
            AND longitude IS NULL
            AND accuracy_meters IS NULL
            AND location_acquired_at IS NULL
        )
    );

ALTER TABLE visual_memories
    DROP CONSTRAINT IF EXISTS visual_memories_media_metadata_consistent;
ALTER TABLE visual_memories
    ADD CONSTRAINT visual_memories_media_metadata_consistent CHECK (
        (
            media_storage_key IS NULL
            AND media_content_type IS NULL
            AND face_redacted_at IS NULL
            AND redaction_version IS NULL
        )
        OR
        (
            media_storage_key IS NOT NULL
            AND media_content_type IS NOT NULL
            AND face_redacted_at IS NOT NULL
            AND redaction_version IS NOT NULL
        )
    );

ALTER TABLE visual_memories
    DROP CONSTRAINT IF EXISTS visual_memories_embedding_consistent;
ALTER TABLE visual_memories
    ADD CONSTRAINT visual_memories_embedding_consistent CHECK (
        (embedding IS NULL AND embedding_model IS NULL)
        OR
        (
            embedding IS NOT NULL
            AND embedding_model IS NOT NULL
            AND vector_dims(embedding) = 768
        )
    );

CREATE INDEX IF NOT EXISTS visual_memories_owner_created_idx
    ON visual_memories (owner_id, created_at DESC);

CREATE INDEX IF NOT EXISTS visual_memories_owner_hash_idx
    ON visual_memories (owner_id, observation_hash, created_at DESC);

CREATE INDEX IF NOT EXISTS visual_memories_expires_idx
    ON visual_memories (expires_at);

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

CREATE TABLE IF NOT EXISTS conversation_turns (
    id uuid PRIMARY KEY,
    owner_id uuid NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    question text NOT NULL CHECK (length(question) BETWEEN 1 AND 500),
    answer text NOT NULL CHECK (length(answer) BETWEEN 1 AND 1200),
    language text NOT NULL CHECK (language IN ('en', 'ar')),
    source text NOT NULL CHECK (length(source) BETWEEN 1 AND 120),
    used_cloud boolean NOT NULL DEFAULT false,
    captured_at timestamptz
);

CREATE INDEX IF NOT EXISTS conversation_turns_owner_created_idx
    ON conversation_turns (owner_id, created_at DESC);

REVOKE ALL ON TABLE conversation_turns FROM PUBLIC;
GRANT SELECT, INSERT, DELETE ON TABLE conversation_turns TO mmdb_app;

ALTER TABLE conversation_turns ENABLE ROW LEVEL SECURITY;
ALTER TABLE conversation_turns FORCE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS conversation_turns_select_own ON conversation_turns;
CREATE POLICY conversation_turns_select_own
    ON conversation_turns
    FOR SELECT
    TO mmdb_app
    USING (
        owner_id = NULLIF(current_setting('app.current_user_id', true), '')::uuid
    );

DROP POLICY IF EXISTS conversation_turns_insert_own ON conversation_turns;
CREATE POLICY conversation_turns_insert_own
    ON conversation_turns
    FOR INSERT
    TO mmdb_app
    WITH CHECK (
        owner_id = NULLIF(current_setting('app.current_user_id', true), '')::uuid
    );

DROP POLICY IF EXISTS conversation_turns_delete_own ON conversation_turns;
CREATE POLICY conversation_turns_delete_own
    ON conversation_turns
    FOR DELETE
    TO mmdb_app
    USING (
        owner_id = NULLIF(current_setting('app.current_user_id', true), '')::uuid
    );
