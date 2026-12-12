-- Down migration for 201_beta_applications_constraints.sql (Segment B, Ref #13980, ADR-345)

ALTER TABLE IF EXISTS public.beta_applications
  DROP CONSTRAINT IF EXISTS beta_applications_trigger_other_match,
  DROP CONSTRAINT IF EXISTS beta_applications_launch_date_nonempty,
  DROP CONSTRAINT IF EXISTS beta_applications_trigger_other_nonempty,
  DROP CONSTRAINT IF EXISTS beta_applications_product_url_nonempty;
