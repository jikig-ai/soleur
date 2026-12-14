// Beta Tester application form: progressive enhancement only (Wave 2b, Ref #13980).
// The form is a plain HTML POST to https://app.soleur.ai/api/apply and works with
// JavaScript off; the server decides every outcome. This script adds:
//   1. the inline "Not a fit during beta" notice when regulated data = Yes, announced
//      through a persistent polite live region (#apply-not-a-fit-live) whose text is set,
//   2. `required` on "Tell us more" only while "Something else" is picked, and a custom
//      validity error when that answer is whitespace only (the server trims it to empty),
//   3. a pending state on the submit button (no double submits),
//   4. two Plausible events with no props: "Apply Form Start" on the first interaction
//      and "Apply Form Submit" when a valid form is submitted.
// The /apply/* result pages count as Plausible page-view goals; no answer is ever
// sent to analytics.
(function () {
  "use strict";
  var form = document.getElementById("apply-form");
  if (!form) return;

  var notice = document.getElementById("apply-not-a-fit-notice");
  var live = document.getElementById("apply-not-a-fit-live");
  var LIVE_TEXT =
    "Not a fit during beta. We can't take on products that handle government, health, " +
    "fintech or crypto data. Submitting with Yes stores none of your answers.";
  var otherField = document.getElementById("apply-trigger-other");
  var submit = form.querySelector('button[type="submit"]');
  var submitLabel = submit ? submit.textContent : "";

  function checkedValue(name) {
    var el = form.querySelector('input[name="' + name + '"]:checked');
    return el ? el.value : "";
  }

  function syncRegulated() {
    var show = checkedValue("regulated_data") === "yes";
    if (notice) notice.hidden = !show;
    // Only write on a change, so re-syncs (pageshow) never re-announce.
    var text = show ? LIVE_TEXT : "";
    if (live && live.textContent !== text) live.textContent = text;
  }

  function syncOtherValidity() {
    if (!otherField) return;
    var blank = otherField.required && otherField.value !== "" && otherField.value.trim() === "";
    otherField.setCustomValidity(blank ? "Please describe what made you look for help." : "");
  }

  function syncTriggerOther() {
    if (otherField) otherField.required = checkedValue("trigger") === "something_else";
    syncOtherValidity();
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
  if (otherField) otherField.addEventListener("input", syncOtherValidity);

  form.addEventListener("submit", function (e) {
    if (form.dataset.pending === "true") {
      e.preventDefault();
      return;
    }
    // Native validation already ran (no `novalidate`); only valid forms reach here.
    form.dataset.pending = "true";
    if (typeof window.plausible === "function") window.plausible("Apply Form Submit");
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
