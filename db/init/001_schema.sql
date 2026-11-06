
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

-- Application code must actually perform face redaction.
-- A timestamp alone cannot prove that an image was redacted.
