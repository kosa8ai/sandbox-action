// Copyright (c) 2026 kosa8. All rights reserved. Proprietary; see LICENSE.

// A stand-in for api.kosa8.com, enough for run.sh: create, exec, delete.
// Prints its port on the first line; appends each call to $MOCK_LOG as
// "METHOD PATH BODY".
//
// Key k8c_live_unpaid gets the 402 a real org without a payment method
// gets. A command containing "exit 3" exits 3.

import { createServer } from "node:http";
import { appendFileSync } from "node:fs";

const log = process.env.MOCK_LOG;

const server = createServer((req, res) => {
  let body = "";
  req.on("data", (c) => { body += c; });
  req.on("end", () => {
    if (log) appendFileSync(log, `${req.method} ${req.url} ${body}\n`);
    const send = (status, obj) => { res.writeHead(status, { "Content-Type": "application/json" }); res.end(JSON.stringify(obj)); };
    const auth = req.headers.authorization || "";
    if (!auth.startsWith("Bearer k8c_live_")) return send(401, { error: "unauthorized", message: "bad key" });
    if (req.method === "POST" && req.url === "/v1/sandboxes") {
      if (auth === "Bearer k8c_live_unpaid") {
        return send(402, {
          error: "payment_required", message: "add a payment method",
          agent_message: "kosa8 Cloud needs a payment method or credit to run more work. Ask the person to open https://app.kosa8.com/#usage",
          upgrade_url: "https://app.kosa8.com/#usage",
        });
      }
      const b = JSON.parse(body || "{}");
      return send(201, { sandbox: { id: "sbx_mock1", state: "running", template: b.template || "base", region: "eu-hel1" } });
    }
    if (req.method === "POST" && req.url === "/v1/sandboxes/sbx_mock1/exec") {
      const { cmd } = JSON.parse(body);
      const line = cmd[2] || "";
      if (line.includes("exit 3")) return send(200, { exit: 3, stdout: "", stderr: "boom\n" });
      return send(200, { exit: 0, stdout: `ran: ${line}\n`, stderr: "" });
    }
    if (req.method === "DELETE" && req.url === "/v1/sandboxes/sbx_mock1") return send(200, { ok: true });
    send(404, { error: "not_found", message: `no route ${req.method} ${req.url}` });
  });
});

server.listen(0, "127.0.0.1", () => {
  console.log(server.address().port);
});
