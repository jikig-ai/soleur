-- Migration 201: Harden beta_applications CHECK constraints (Segment B, Ref #13980, ADR-345)
--
-- Migration 200_beta_applications.sql was applied to dev at blob 62a4334a5908e9defc645dce28577b0507d62e76
-- (immutable per #8583). This follow-up migration adds the non-empty CHECK constraints on nullable text
-- columns and the cross-column trigger_other consistency constraint.

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.beta_applications'::regclass
      AND conname = 'beta_applications_product_url_nonempty'
  ) THEN
    ALTER TABLE public.beta_applications
      ADD CONSTRAINT beta_applications_product_url_nonempty
      CHECK (product_url IS NULL OR char_length(product_url) BETWEEN 1 AND 255);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.beta_applications'::regclass
      AND conname = 'beta_applications_trigger_other_nonempty'
  ) THEN
    ALTER TABLE public.beta_applications
      ADD CONSTRAINT beta_applications_trigger_other_nonempty
      CHECK (trigger_other IS NULL OR char_length(trigger_other) BETWEEN 1 AND 500);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.beta_applications'::regclass
      AND conname = 'beta_applications_launch_date_nonempty'
  ) THEN
    ALTER TABLE public.beta_applications
      ADD CONSTRAINT beta_applications_launch_date_nonempty
      CHECK (launch_date IS NULL OR char_length(launch_date) BETWEEN 1 AND 40);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.beta_applications'::regclass
      AND conname = 'beta_applications_trigger_other_match'
  ) THEN
    ALTER TABLE public.beta_applications
      ADD CONSTRAINT beta_applications_trigger_other_match
      CHECK (
        (trigger = 'something_else' AND trigger_other IS NOT NULL AND char_length(trigger_other) BETWEEN 1 AND 500)
        OR (trigger <> 'something_else' AND trigger_other IS NULL)
      );
  END IF;
END $$;
