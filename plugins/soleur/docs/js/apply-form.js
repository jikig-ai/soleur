// Beta Tester application form: progressive enhancement only (Wave 2b, Ref #13980).
// The form is a plain HTML POST to https://app.soleur.ai/api/apply and works with
// JavaScript off; the server decides every outcome. This script adds:
//   1. the inline "Not a fit during beta" notice when regulated data = Yes,
//   2. `required` on "Tell us more" only while "Something else" is picked,
//   3. a pending state on the submit button (no double submits),
//   4. one Plausible event, "Apply Form Start", on the first interaction.
// The /apply/* result pages count as Plausible page-view goals; no answer is ever
// sent to analytics.
(function () {
  "use strict";
  var form = document.getElementById("apply-form");
  if (!form) return;

  var notice = document.getElementById("apply-not-a-fit-notice");
  var otherField = document.getElementById("apply-trigger-other");
  var submit = form.querySelector('button[type="submit"]');
  var submitLabel = submit ? submit.textContent : "";

  function checkedValue(name) {
    var el = form.querySelector('input[name="' + name + '"]:checked');
    return el ? el.value : "";
  }

  function syncRegulated() {
    if (notice) notice.hidden = checkedValue("regulated_data") !== "yes";
  }

  function syncTriggerOther() {
    if (otherField) otherField.required = checkedValue("trigger") === "something_else";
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
    if (name === "regulated_data") syncRegulated();
    if (name === "trigger") syncTriggerOther();
  });
  form.addEventListener("input", markStarted, { once: true });

  form.addEventListener("submit", function (e) {
    if (form.dataset.pending === "true") {
      e.preventDefault();
      return;
    }
    // Native validation already ran (no `novalidate`); only valid forms reach here.
    form.dataset.pending = "true";
    form.setAttribute("aria-busy", "true");
    if (submit) {
      submit.disabled = true;
      submit.textContent = "Sending application…";
    }
  });

  // Back-forward cache: restore the button if the visitor navigates back.
  window.addEventListener("pageshow", function () {
    form.dataset.pending = "false";
    form.removeAttribute("aria-busy");
    if (submit) {
      submit.disabled = false;
      submit.textContent = submitLabel;
    }
    syncRegulated();
    syncTriggerOther();
  });

  syncRegulated();
  syncTriggerOther();
})();
