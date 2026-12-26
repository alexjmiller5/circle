import { test, expect } from "bun:test";
import { push } from "./apns.js";
test("APNs signs the right topic and isolates the sandbox without exposing names", async () => {
  const key = await crypto.subtle.generateKey(
    { name: "ECDSA", namedCurve: "P-256" },
    true,
    ["sign", "verify"],
  );
  const privateKey = Buffer.from(
    await crypto.subtle.exportKey("pkcs8", key.privateKey),
  ).toString("base64");
  const env = {
    CIRCLE_CONFIG: JSON.stringify({
      topic: "org.example.app",
      hideNames: true,
    }),
    APNS: JSON.stringify({ privateKey, keyId: "KEY", teamId: "TEAM" }),
  };
  const status = await push(
    env,
    { environment: "development", token: "aa" },
    { name: "Sample", kind: "nearby" },
    async (url, r) => {
      expect(r.redirect).toBe("manual");
      expect(new URL(url).host).toBe("api.sandbox.push.apple.com");
      expect(r.headers["apns-topic"]).toBe("org.example.app");
      expect(r.body).not.toContain("Sample");
      const [h, p, s] = r.headers.authorization.slice(7).split(".");
      expect(
        await crypto.subtle.verify(
          { name: "ECDSA", hash: "SHA-256" },
          key.publicKey,
          Buffer.from(s, "base64url"),
          new TextEncoder().encode(h + "." + p),
        ),
      ).toBe(true);
      return new Response(null, { status: 200 });
    },
  );
  expect(status).toBe(200);
});
