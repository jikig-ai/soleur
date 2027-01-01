// An upstream that loses requests (#14436). It offers HTTP/1.1 only and never closes an idle connection by itself. It answers every
// request, except one that `loses` picks and that is not the first on its connection: that one is read to its last byte, and then the
// connection is closed with no reply. A client that sends it again does so on a new connection, where it is the first and gets an
// answer. So the number of arrivals says how often it was sent. Test path only; plain Node ESM, zero dependencies.
import https from "node:https";

/** @typedef {{ method: string, url: string, httpVersion: string, connection: number, position: number, bodyBytes: number, replayKey: boolean, picked: boolean, answered: boolean }} Arrival */

/**
 * @param {{ key: Buffer, cert: Buffer, loses: (method: string, path: string) => boolean }} o
 * @returns {Promise<{ port: number, arrivals: Arrival[], close: () => void }>}
 */
export async function startReplayUpstream({ key, cert, loses }) {
  /** @type {Arrival[]} */
  const arrivals = [];
  let connections = 0;
  /** @type {WeakMap<object, { connection: number, requests: number }>} */
  const seen = new WeakMap();
  const server = https.createServer({ key, cert, ALPNProtocols: ["http/1.1"] }, (req, res) => {
    const on = seen.get(req.socket) ?? { connection: ++connections, requests: 0 };
    on.requests += 1;
    seen.set(req.socket, on);
    const position = on.requests;
    const [method, url] = [String(req.method), String(req.url)];
    const picked = loses(method, url.split("?")[0]);
    let bodyBytes = 0;
    req.on("data", (d) => { bodyBytes += d.length; });
    req.on("end", () => {
      const answered = !picked || position === 1;
      arrivals.push({ method, url, httpVersion: req.httpVersion, connection: on.connection, position, bodyBytes, replayKey: Object.keys(req.headers).some((name) => name.endsWith("idempotency-key")), picked, answered });
      if (!answered) {
        req.socket.destroy();
        return;
      }
      res.writeHead(200, { "content-type": "application/json", "content-length": "2" });
      res.end("{}");
    });
  });
  server.keepAliveTimeout = 0;
  await new Promise((resolve, reject) => {
    server.once("error", reject);
    server.listen(0, "127.0.0.1", () => resolve(undefined));
  });
  const address = server.address();
  if (address === null || typeof address === "string") throw new Error("replay-upstream: no port");
  return {
    port: address.port,
    arrivals,
    close: () => {
      server.closeAllConnections();
      server.close();
    },
  };
}

/**
 * The picked requests among `arrivals`: how many came, and whether the first was lost on a connection that had carried another. When
 * `firstLost` is false the count says nothing, because nothing was there to send again.
 * @param {readonly Arrival[]} arrivals
 */
export function lostRequest(arrivals) {
  const picked = arrivals.filter((a) => a.picked);
  return {
    arrived: picked.length,
    http11Only: arrivals.length > 0 && arrivals.every((a) => a.httpVersion === "1.1"),
    firstLost: picked.length > 0 && !picked[0].answered && picked[0].position >= 2,
    keyArrived: picked.some((a) => a.replayKey),
    bodyBytes: picked.map((a) => a.bodyBytes),
  };
}
