CREATE SCHEMA hr;
REVOKE ALL ON SCHEMA hr FROM PUBLIC;

CREATE TABLE hr.company (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code text NOT NULL UNIQUE CHECK (code ~ '^[A-Z0-9_-]{2,20}$'),
  name_ar text NOT NULL CHECK (length(trim(name_ar)) > 0),
  name_en text NOT NULL CHECK (length(trim(name_en)) > 0),
  name_fr text NOT NULL CHECK (length(trim(name_fr)) > 0),
  archived_at timestamptz
);

CREATE TABLE hr.app_user (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  username text NOT NULL UNIQUE CHECK (username = lower(trim(username)) AND username <> ''),
  password_hash text NOT NULL CHECK (password_hash <> ''),
  disabled_at timestamptz
);

CREATE TABLE hr.membership (
  company_id uuid NOT NULL REFERENCES hr.company(id),
  user_id uuid NOT NULL REFERENCES hr.app_user(id),
  PRIMARY KEY (company_id, user_id)
);

CREATE TABLE hr.permission_grant (
  company_id uuid NOT NULL,
  user_id uuid NOT NULL,
  permission text NOT NULL,
  PRIMARY KEY (company_id, user_id, permission),
  FOREIGN KEY (company_id, user_id) REFERENCES hr.membership(company_id, user_id)
);

CREATE TABLE hr.session (
  token_digest bytea PRIMARY KEY CHECK (octet_length(token_digest) = 32),
  user_id uuid NOT NULL REFERENCES hr.app_user(id),
  issued_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL CHECK (expires_at > issued_at),
  revoked_at timestamptz
);

CREATE TABLE hr.audit_event (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid REFERENCES hr.company(id),
  user_id uuid REFERENCES hr.app_user(id),
  action text NOT NULL CHECK (length(trim(action)) > 0),
  resource_id uuid,
  occurred_at timestamptz NOT NULL DEFAULT now(),
  details jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(details) = 'object')
);

CREATE INDEX audit_event_company_date_idx ON hr.audit_event(company_id, occurred_at DESC);
CREATE INDEX membership_user_idx ON hr.membership(user_id);
CREATE INDEX session_user_idx ON hr.session(user_id, expires_at);

