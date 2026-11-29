CREATE TABLE accounts (account_id bigint PRIMARY KEY, owner_name text NOT NULL, effective_at timestamptz NOT NULL);
CREATE TABLE change_queue (
  event_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  account_id bigint NOT NULL, owner_name text NOT NULL, effective_at timestamptz NOT NULL,
  delivered boolean NOT NULL DEFAULT false
);
CREATE INDEX pending_events ON change_queue(event_id) WHERE NOT delivered;
CREATE FUNCTION capture_change() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'UPDATE' THEN
    IF NEW.effective_at <= OLD.effective_at OR NEW.account_id <> OLD.account_id THEN
      RAISE EXCEPTION 'stable key and increasing effective time required';
    END IF;
    IF NEW.owner_name IS NOT DISTINCT FROM OLD.owner_name THEN
      RETURN NEW;
    END IF;
  END IF;
  INSERT INTO change_queue(account_id,owner_name,effective_at)
    VALUES(NEW.account_id,NEW.owner_name,NEW.effective_at);
  RETURN NEW;
END $$;
CREATE TRIGGER capture AFTER INSERT OR UPDATE ON accounts FOR EACH ROW EXECUTE FUNCTION capture_change();
INSERT INTO accounts VALUES (101,'Анна','2026-02-15T00:00:00Z');
UPDATE accounts SET owner_name='Анна',effective_at='2026-02-20T00:00:00Z' WHERE account_id=101;
UPDATE accounts SET owner_name='Борис',effective_at='2026-03-05T00:00:00Z' WHERE account_id=101;

-- A repeated save must preserve the first ownership interval.
DO $$
BEGIN
  IF (SELECT count(*) FROM change_queue WHERE account_id = 101) <> 2
     OR NOT EXISTS (SELECT FROM change_queue WHERE account_id = 101
                    AND owner_name = 'Анна' AND effective_at = '2026-02-15T00:00:00Z')
     OR NOT EXISTS (SELECT FROM change_queue WHERE account_id = 101
                    AND owner_name = 'Борис' AND effective_at = '2026-03-05T00:00:00Z') THEN
    RAISE EXCEPTION 'Expected two owner changes for account 101';
  END IF;
END $$;
