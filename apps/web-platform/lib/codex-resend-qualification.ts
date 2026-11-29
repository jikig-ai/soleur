export function codexResendQualified(): boolean {
  // The client hold remains unconditional until durable, scope-bound claim
  // status and cross-socket fencing are verified.
  return false;
}
