// Beta Tester application form: progressive enhancement only (Wave 2b, Ref #13980, #14090).
// The form is a plain HTML POST to https://app.soleur.ai/api/apply and works with
// JavaScript off; the server decides every outcome. This script adds:
//   1. regulated-data-first gating: when regulated_data = Yes, hides & disables
//      Steps 1-3 (#apply-eligible-fields), shows the inline "Not a fit during beta"
//      notice, announces it through a persistent polite live region
//      (#apply-not-a-fit-live), switches email to optional unless beta_updates_opt_in
//      is ticked, guards against email typed without ticking the opt-in box, and
//      swaps the submit label cleanly,
//   2. `required` on "Tell us more" only while "Something else" is picked (and only
//      when Steps 1-3 are enabled), with whitespace-only custom validity,
//   3. a pending state on the submit button (no double submits) restored on pageshow,
//   4. two Plausible events with no props: "Apply Form Start" on the first interaction
//      and "Apply Form Submit" only for eligible (non-regulated) submissions.
// The /apply/* result pages count as Plausible page-view goals; no answer is ever
// sent to analytics.
(function () {
  "use strict";
  var form = document.getElementById("apply-form");
  if (!form) return;

  var notice = document.getElementById("apply-not-a-fit-notice");
  var live = document.getElementById("apply-not-a-fit-live");
  var eligibleFields = document.getElementById("apply-eligible-fields");
  var eligibleFieldsets = eligibleFields
    ? eligibleFields.querySelectorAll("fieldset")
    : [];
  var emailInput = document.getElementById("apply-email");
  var emailHint = document.getElementById("apply-email-hint");
  var optInInput = form.querySelector('input[name="beta_updates_opt_in"]');
  var footnote = document.getElementById("apply-footnote");
  var otherField = document.getElementById("apply-trigger-other");
  var submit = form.querySelector('button[type="submit"]');
  var defaultSubmitLabel = submit ? submit.textContent : "Send application";
  var defaultEmailHint = emailHint
    ? emailHint.textContent
    : "We reply to every application by email.";

  var LIVE_TEXT =
    "Not a fit during beta. We can't take on products that handle government, health, " +
    "fintech or crypto data. The remaining application questions have been hidden. " +
    "You can stop here, or enter your email and tick the beta-updates box below to hear " +
    "when regulated support opens.";
  var REGULATED_EMAIL_HINT_UNCHECKED =
    "Used only if you tick the beta-updates box below. Otherwise nothing is stored.";
  var REGULATED_EMAIL_HINT_CHECKED =
    "We'll send a confirmation email via Buttondown when you submit.";

  function checkedValue(name) {
    var el = form.querySelector('input[name="' + name + '"]:checked');
    return el ? el.value : "";
  }

  function syncOtherValidity() {
    if (!otherField) return;
    var isDisabled =
      otherField.disabled ||
      (typeof otherField.matches === "function" && otherField.matches(":disabled"));
    var blank =
      !isDisabled &&
      otherField.required &&
      otherField.value !== "" &&
      otherField.value.trim() === "";
    otherField.setCustomValidity(
      blank ? "Please describe what made you look for help." : "",
    );
  }

  function syncTriggerOther() {
    if (otherField) {
      otherField.required =
        checkedValue("regulated_data") !== "yes" &&
        checkedValue("trigger") === "something_else";
    }
    syncOtherValidity();
  }

  function syncRegulated() {
    var regulated = checkedValue("regulated_data") === "yes";
    var optInChecked = Boolean(optInInput && optInInput.checked);

    if (notice) notice.hidden = !regulated;
    if (eligibleFields) eligibleFields.hidden = regulated;
    for (var i = 0; i < eligibleFieldsets.length; i++) {
      eligibleFieldsets[i].disabled = regulated;
    }
    if (footnote) footnote.hidden = regulated;

    if (regulated) {
      if (emailInput) emailInput.required = optInChecked;
      if (emailHint) {
        emailHint.textContent = optInChecked
          ? REGULATED_EMAIL_HINT_CHECKED
          : REGULATED_EMAIL_HINT_UNCHECKED;
      }
      if (optInInput) {
        var typedWithoutOptIn =
          !optInChecked && emailInput && emailInput.value.trim() !== "";
        optInInput.setCustomValidity(
          typedWithoutOptIn
            ? "Tick this box to receive regulated-support updates, or clear your email to continue without saving."
            : "",
        );
      }
      if (submit && form.dataset.pending !== "true") {
        submit.textContent = optInChecked
          ? "Notify me when regulated support opens"
          : "Continue (nothing saved)";
      }
    } else {
      if (emailInput) emailInput.required = true;
      if (emailHint) emailHint.textContent = defaultEmailHint;
      if (optInInput) optInInput.setCustomValidity("");
      if (submit && form.dataset.pending !== "true") {
        submit.textContent = defaultSubmitLabel;
      }
    }

    // Only write on a change, so re-syncs (pageshow / typing) never re-announce.
    var text = regulated ? LIVE_TEXT : "";
    if (live && live.textContent !== text) live.textContent = text;

    // Re-sync conditional trigger_other AFTER fieldsets are enabled/disabled.
    syncTriggerOther();
  }

  var started = false;
  function markStarted() {
    if (started) return;
    started = true;
    if (typeof window.plausible === "function") window.plausible("Apply Form Start");
  }

  form.addEventListener("change", function (e) {
    markStarted();
    var name = e.target && e.target.name;
    if (name === "regulated_data" || name === "beta_updates_opt_in") {
      syncRegulated();
    } else if (name === "email" && checkedValue("regulated_data") === "yes") {
      syncRegulated();
    } else if (name === "trigger") {
      syncTriggerOther();
    }
  });
  form.addEventListener("input", function (e) {
    markStarted();
    var target = e.target;
    if (target === otherField) syncOtherValidity();
    if (target === emailInput && checkedValue("regulated_data") === "yes") {
      syncRegulated();
    }
  });

  form.addEventListener("submit", function (e) {
    if (form.dataset.pending === "true") {
      e.preventDefault();
      return;
    }
    // Native validation already ran (no `novalidate`); only valid forms reach here.
    var regulated = checkedValue("regulated_data") === "yes";
    var optInChecked = Boolean(optInInput && optInInput.checked);
    form.dataset.pending = "true";
    if (!regulated && typeof window.plausible === "function") {
      window.plausible("Apply Form Submit");
    }
    form.setAttribute("aria-busy", "true");
    if (submit) {
      submit.disabled = true;
      submit.textContent = regulated
        ? optInChecked
          ? "Sending request\u2026"
          : "Continuing\u2026"
        : "Sending application\u2026";
    }
  });

  // Back-forward cache: restore button and state if the visitor navigates back.
  window.addEventListener("pageshow", function () {
    form.dataset.pending = "false";
    form.removeAttribute("aria-busy");
    if (submit) submit.disabled = false;
    syncRegulated();
  });

  syncRegulated();
})();
