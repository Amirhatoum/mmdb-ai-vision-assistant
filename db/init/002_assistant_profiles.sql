-- Per-account assistant voice preferences. Idempotent: safe to re-apply to
-- an existing database (docker exec ... psql -f) without touching other data.
CREATE TABLE IF NOT EXISTS assistant_profiles (
    owner_id uuid PRIMARY KEY,
    preferred_language text NOT NULL DEFAULT 'auto'
        CHECK (preferred_language IN ('auto', 'en', 'ar')),
    gender_preference text NOT NULL DEFAULT 'unspecified'
        CHECK (gender_preference IN ('female', 'male', 'unspecified')),
    voice_id text NOT NULL DEFAULT ''
        CHECK (voice_id ~ '^[A-Za-z0-9_-]{0,64}$'),
    voice_style text NOT NULL DEFAULT 'natural'
        CHECK (voice_style IN ('natural', 'calm', 'expressive')),
    speech_rate real NOT NULL DEFAULT 1.0
        CHECK (speech_rate BETWEEN 0.7 AND 1.2),
    updated_at timestamptz NOT NULL DEFAULT now()
);

REVOKE ALL ON TABLE assistant_profiles FROM PUBLIC;
GRANT SELECT, INSERT, UPDATE ON TABLE assistant_profiles TO mmdb_app;

ALTER TABLE assistant_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE assistant_profiles FORCE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS assistant_profiles_select_own ON assistant_profiles;
CREATE POLICY assistant_profiles_select_own
    ON assistant_profiles
    FOR SELECT
    TO mmdb_app
    USING (
        owner_id = NULLIF(current_setting('app.current_user_id', true), '')::uuid
    );

DROP POLICY IF EXISTS assistant_profiles_insert_own ON assistant_profiles;
CREATE POLICY assistant_profiles_insert_own
    ON assistant_profiles
    FOR INSERT
    TO mmdb_app
    WITH CHECK (
        owner_id = NULLIF(current_setting('app.current_user_id', true), '')::uuid
    );

DROP POLICY IF EXISTS assistant_profiles_update_own ON assistant_profiles;
CREATE POLICY assistant_profiles_update_own
    ON assistant_profiles
    FOR UPDATE
    TO mmdb_app
    USING (
        owner_id = NULLIF(current_setting('app.current_user_id', true), '')::uuid
    )
    WITH CHECK (
        owner_id = NULLIF(current_setting('app.current_user_id', true), '')::uuid
    );
