# Tasks: start the browser Sentry SDK again (Ref #14616)

Plan: `knowledge-base/project/plans/2026-12-24-bug-browser-error-reports-off-in-production-plan.md`. Legal wording: `legal-texts.md` in this folder. Step numbers are the plan's.

## 0. Preconditions

- [ ] 0.1 Read the live sign-in page again; stop if the start is already there
- [ ] 0.2 Prove the envelope harness with one throwaway test
- [ ] 0.3 Check the type of `captureRouterTransitionStart`

## 1. Bundle check, red first

- [ ] 1.1 Write the check script and its fixture suite
- [ ] 1.2 Wire Dockerfile, `.dockerignore`, `ci.yml`, `egress-chain-measure.yml`
- [ ] 1.3 Add the builder build arguments, fix the two readers, regenerate the suite tables
- [ ] 1.4 Push this step alone, wait for the red `web-platform-build` run, keep its link

## 2. Payload and header tests, red

- [ ] 2.1 Harness, visitor file, probe file
- [ ] 2.2 Adjust the three client tests and the two header tests

## 3. Start, scrub, header

- [ ] 3.1 Move the file, export the router hook, extend the test mocks
- [ ] 3.2 Marker read, `init` options, `try/catch`
- [ ] 3.3 String scrub (document paths to the end of the string, wider emails), key removal including `shape` and `newValue`, breadcrumb rules
- [ ] 3.4 `failClosed` wrapper, and an internal-event handler that never throws and removes the error text
- [ ] 3.5 Cap; only sent events count
- [ ] 3.6 Remove the violation-report option
- [ ] 3.7 `routeManifestInjection: false`
- [ ] 3.8 Remove the `installed: false` report and add the C10 comment (plan step 3.11)
- [ ] 3.9 Named tests and `tsc` green; push; `web-platform-build` green

## 4. Rename sweep

- [ ] 4.1 `CACHE_NAME` v11 and its two tests
- [ ] 4.2 Reference sweep; AC7 command

## 5. Legal, register, ADR, model

- [ ] 5.1 Four documents, four mirrors, pins, PA8, breach register; `scripts/lint-legal-registers.sh`
- [ ] 5.2 LIA and compliance posture
- [ ] 5.3 ADR-259, `model.c4`, re-render
- [ ] 5.4 CLO attestation and determination files (merge gate)

## 6. PR

- [ ] 6.1 PR body: run links, sizes, legal line, approval sentence, changelog line
- [ ] 6.2 `Ref`, not `Closes`
- [ ] 6.3 Take #9178 off the sweeper; comment there and on #14417
- [ ] 6.4 File the two follow-up issues
- [ ] 6.5 Check the dates in the texts against the merge day

## 7. After the deploy

- [ ] 7.1 Live check prints `present`; no `report-uri`
- [ ] 7.2 Probe load
- [ ] 7.3 Visitor load
- [ ] 7.4 Live Privacy Policy
- [ ] 7.5 Close #14616; comment on #14596
