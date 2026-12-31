/**
 * Removes a run's credentials from what a harness prints or writes (#14436): each one as it is, and inside base64, where a
 * `Basic` header carries it behind a user name. Base64 packs three bytes into four characters, so a credential reads in one of
 * three ways, by how many bytes stand before it. The characters it shares with its neighbours are left: they hold a few bits.
 */

/** @param {string} secret @returns {string[]} the parts of a base64 text that only this credential decides, in both alphabets */
export function base64Forms(secret) {
  const bytes = Buffer.from(secret, "utf8");
  const forms = [0, 1, 2].flatMap((before) => {
    const padded = Buffer.concat([Buffer.alloc(before), bytes]);
    const [from, to] = [Math.ceil((before * 8) / 6), Math.floor((padded.length * 8) / 6)];
    return [padded.toString("base64").slice(from, to), padded.toString("base64url").slice(from, to)];
  });
  return [...new Set(forms)];
}

/** Whether a text holds a credential, as it is or in base64 behind any user name. @param {unknown} text @param {string} secret */
export const carries = (text, secret) => [secret, ...base64Forms(secret)].some((form) => String(text).includes(form));

/** This run's credentials. A harness adds each one when it draws it. */
export const SECRETS = /** @type {Set<string>} */ (new Set());

/**
 * Text for a log or a record, on one line and at most `n` characters. Scrubbed before it is cut: a cut credential would no longer
 * be recognised.
 * @param {unknown} text
 * @param {number} [n]
 */
export const short = (text, n = 300) => scrubSecrets(String(text ?? ""), SECRETS).replace(/\s+/g, " ").trim().slice(0, n);

/**
 * Every later write to `stream` is scrubbed first. `secrets` is read at each write, so a credential drawn later counts too.
 * @param {{ write: (chunk: string) => unknown }} stream
 * @param {Iterable<string>} secrets
 */
export function scrubStream(stream, secrets) {
  const write = stream.write.bind(stream);
  stream.write = (chunk) => write(scrubSecrets(String(chunk), secrets));
}

/**
 * An error thrown in a callback ends the process here, scrubbed, instead of in Node's own print of it.
 * @param {string} name
 */
export function scrubCrashes(name) {
  process.on("uncaughtException", (e) => {
    console.error(`${name}: uncaught: ${short(e?.stack ?? e, 2000)}`);
    process.exit(2);
  });
}

/** @param {string} text @param {Iterable<string>} secrets @returns {string} */
export function scrubSecrets(text, secrets) {
  let out = text;
  for (const secret of secrets) {
    if (!secret) continue;
    for (const form of [secret, ...base64Forms(secret)]) out = out.split(form).join("<redacted>");
  }
  return out;
}
