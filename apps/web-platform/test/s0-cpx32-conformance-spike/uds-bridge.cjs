"use strict";
/**
 * Stage-0 Bundled S2-8 / S0-3 Persistent Pure-JS node:http UDS Streaming Bridge.
 *
 * Bridges localhost TCP HTTP requests inside a `--network=none --host-uds=open` sandbox
 * directly onto a host-mounted Unix domain socket (`socketPath`) using persistent HTTP/1.1
 * keep-alive sockets (`http.Agent({ keepAlive: true })`) and propagates upstream premature
 * disconnects / CUT_SHORT aborts as real downstream TCP RST (`req.socket.resetAndDestroy()`).
 *
 * Zero external dependencies; runs directly on Node inside runsc without spawning per-connection
 * helper processes.
 */
const http = require("node:http");

function createUdsStreamingBridge({ listenHost = "127.0.0.1", listenPort = 0, socketPath }) {
  if (typeof socketPath !== "string" || socketPath.length === 0) {
    throw new Error("socketPath is required");
  }

  const agent = new http.Agent({
    keepAlive: true,
    maxSockets: 16,
    maxFreeSockets: 8,
  });

  const server = http.createServer((clientReq, clientRes) => {
    const upstreamReq = http.request(
      {
        socketPath,
        agent,
        method: clientReq.method,
        path: clientReq.url || "/",
        headers: { ...clientReq.headers },
      },
      (upstreamRes) => {
        let endedCleanly = false;
        clientRes.writeHead(upstreamRes.statusCode || 502, upstreamRes.headers);
        upstreamRes.on("data", (chunk) => {
          if (!clientRes.destroyed) {
            clientRes.write(chunk);
          }
        });
        upstreamRes.on("end", () => {
          endedCleanly = true;
          if (!clientRes.writableEnded && !clientRes.destroyed) {
            clientRes.end();
          }
        });
        upstreamRes.on("aborted", () => {
          if (!endedCleanly && clientReq.socket && !clientReq.socket.destroyed) {
            clientReq.socket.resetAndDestroy();
          }
        });
        upstreamRes.on("close", () => {
          if (!endedCleanly && clientReq.socket && !clientReq.socket.destroyed) {
            clientReq.socket.resetAndDestroy();
          }
        });
      },
    );

    upstreamReq.on("error", () => {
      if (!clientRes.headersSent) {
        clientRes.writeHead(502, { "content-type": "text/plain" });
        clientRes.end("upstream_uds_error");
      } else if (clientReq.socket && !clientReq.socket.destroyed) {
        clientReq.socket.resetAndDestroy();
      }
    });

    clientReq.on("aborted", () => {
      upstreamReq.destroy();
    });

    clientReq.pipe(upstreamReq);
  });

  return {
    start() {
      return new Promise((resolve, reject) => {
        server.once("error", reject);
        server.listen(listenPort, listenHost, () => {
          server.removeListener("error", reject);
          const addr = server.address();
          resolve({
            host: typeof addr === "object" && addr ? addr.address : listenHost,
            port: typeof addr === "object" && addr ? addr.port : listenPort,
          });
        });
      });
    },
    close() {
      agent.destroy();
      return new Promise((resolve) => {
        server.close(() => resolve());
      });
    },
  };
}

module.exports = { createUdsStreamingBridge };

if (require.main === module) {
  const socketPath = process.env.S0_UDS_SOCKET_PATH || process.argv[2];
  const listenPort = Number(process.env.S0_BRIDGE_PORT || process.argv[3] || "18080");
  const bridge = createUdsStreamingBridge({ socketPath, listenPort });
  bridge
    .start()
    .then(({ host, port }) => {
      process.stdout.write(`UDS_BRIDGE_READY host=${host} port=${port}\n`);
    })
    .catch((err) => {
      process.stderr.write(`UDS_BRIDGE_ERROR ${err.message}\n`);
      process.exit(1);
    });
}
