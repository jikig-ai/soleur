export function codexDispatchQualified(): boolean {
  // The WS hold remains unconditional until durable claim/status fencing is verified.
  return false;
}
