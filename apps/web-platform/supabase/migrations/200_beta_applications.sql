-- Migration 200: Beta Tester application intake table (Segment B, #13980, ADR-345)
--
-- GDPR Art. 30 Processing Activity: PA-41 (Beta Tester application intake).
-- Lawful basis: Art. 6(1)(b) GDPR (steps taken at the data subject's request
--   prior to entering into a contract). Purpose-limited to eligibility
--   screening and Beta Tester onboarding; not imported into beta_contacts CRM
--   and not used for marketing (Buttondown opt-in is a separate Art. 6(1)(a)
--   double opt-in under PA-6).
-- Special categories (Art. 9): None stored. Regulated-data "yes" submissions
--   perform zero insert and emit zero PII logs.
-- Retention (Art. 5(1)(e), CLO ruling 2026-12-12): 12 months from created_at
--   for unconverted applications (or earlier on Art. 17 erasure request keyed
--   on lower-cased email); converted partners' intake rows expire on onboarding
--   completion or at the same 12-month ceiling from created_at, whichever is
--   earlier. Executed via periodic manual service-role purge keyed on
--   created_at during low-volume beta; automated purge mandatory before the
--   earliest row reaches 12 months or volume exceeds 50 applications/month.
-- Access control (Art. 32): RLS enabled; zero policies for anon/authenticated;
--   REVOKE ALL from PUBLIC, anon, and authenticated; service_role insert/admin
--   only.
-- Never stored: IP address, user agent, referrer, exact revenue, exact team
--   size, GitHub username, phone, postal address, or regulated-data category.

CREATE TABLE IF NOT EXISTS public.beta_applications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), -- LAWFUL_BASIS: Art. 6(1)(b) steps taken at the data subject's request before entering a contract
  product_name text NOT NULL CHECK (char_length(product_name) BETWEEN 1 AND 120), -- LAWFUL_BASIS: Art. 6(1)(b) steps taken at the data subject's request before entering a contract
  product_url text CHECK (product_url IS NULL OR char_length(product_url) BETWEEN 1 AND 255), -- LAWFUL_BASIS: Art. 6(1)(b) steps taken at the data subject's request before entering a contract
  stage text NOT NULL CHECK (stage IN ('pre_launch', 'beta', 'early_paying')), -- LAWFUL_BASIS: Art. 6(1)(b) steps taken at the data subject's request before entering a contract
  mrr_band text NOT NULL CHECK (mrr_band IN ('0', 'up_to_10k', 'over_10k')), -- LAWFUL_BASIS: Art. 6(1)(b) steps taken at the data subject's request before entering a contract
  team_size_band text NOT NULL CHECK (team_size_band IN ('1', '2_3', '4_5', '6_plus')), -- LAWFUL_BASIS: Art. 6(1)(b) steps taken at the data subject's request before entering a contract
  has_developer text CHECK (has_developer IS NULL OR has_developer IN ('yes', 'no')), -- LAWFUL_BASIS: Art. 6(1)(b) steps taken at the data subject's request before entering a contract
  github_ownership text NOT NULL CHECK (github_ownership IN ('yes', 'no', 'not_sure')), -- LAWFUL_BASIS: Art. 6(1)(b) steps taken at the data subject's request before entering a contract
  hosting text NOT NULL CHECK (hosting IN ('gcp', 'aws', 'azure', 'hetzner', 'digitalocean', 'scaleway', 'ovh', 'vercel', 'other', 'dont_know')), -- LAWFUL_BASIS: Art. 6(1)(b) steps taken at the data subject's request before entering a contract
  trigger text NOT NULL CHECK (trigger IN ('freelancer_or_cofounder_left', 'security_questionnaire', 'app_broke_with_users', 'launch_date', 'something_else')), -- LAWFUL_BASIS: Art. 6(1)(b) steps taken at the data subject's request before entering a contract
  trigger_other text CHECK (trigger_other IS NULL OR char_length(trigger_other) BETWEEN 1 AND 500), -- LAWFUL_BASIS: Art. 6(1)(b) steps taken at the data subject's request before entering a contract
  launch_date text CHECK (launch_date IS NULL OR char_length(launch_date) BETWEEN 1 AND 40), -- LAWFUL_BASIS: Art. 6(1)(b) steps taken at the data subject's request before entering a contract
  email text NOT NULL CHECK (char_length(email) BETWEEN 3 AND 254 AND email = lower(email)), -- LAWFUL_BASIS: Art. 6(1)(b) steps taken at the data subject's request before entering a contract
  created_at timestamptz NOT NULL DEFAULT now(), -- LAWFUL_BASIS: Art. 6(1)(b) steps taken at the data subject's request before entering a contract
  CONSTRAINT beta_applications_trigger_other_match CHECK (
    (trigger = 'something_else' AND trigger_other IS NOT NULL AND char_length(trigger_other) BETWEEN 1 AND 500)
    OR (trigger <> 'something_else' AND trigger_other IS NULL)
  )
);

-- Indexes supporting Art. 17 erasure by lower-cased email and 12-month purge by created_at.
CREATE INDEX IF NOT EXISTS beta_applications_email_idx
  ON public.beta_applications (email);

CREATE INDEX IF NOT EXISTS beta_applications_created_at_idx
  ON public.beta_applications (created_at);

-- Deny-all RLS: enabled with ZERO policies for anon/authenticated, plus explicit REVOKE.
ALTER TABLE public.beta_applications ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.beta_applications FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE public.beta_applications TO service_role;
