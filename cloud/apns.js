const encode = (bytes) =>
  btoa(String.fromCharCode(...new Uint8Array(bytes)))
    .replaceAll("+", "-")
    .replaceAll("/", "_")
    .replace(/=+$/, "");
const json = (x) => encode(new TextEncoder().encode(JSON.stringify(x)));
let cached;
async function provider(secret) {
  const { privateKey, teamId, keyId } = JSON.parse(secret);
  const now = Math.floor(Date.now() / 1000);
  if (cached?.id === keyId && cached.at > now - 3000) return cached.token;
  const key = await crypto.subtle.importKey(
    "pkcs8",
    Uint8Array.from(atob(privateKey), (c) => c.charCodeAt(0)),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
  const data =
    json({ alg: "ES256", kid: keyId }) + "." + json({ iss: teamId, iat: now });
  const signature = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    key,
    new TextEncoder().encode(data),
  );
  cached = { id: keyId, at: now, token: data + "." + encode(signature) };
  return cached.token;
}
export async function push(env, device, alert, transport = fetch) {
  const { topic, hideNames } = JSON.parse(env.CIRCLE_CONFIG);
  const name = hideNames ? "Someone" : alert.name;
  const [title, body] = {
    test: [
      "Circle test",
      "This phone can receive Circle alerts from the cloud.",
    ],
    nearby: [
      name + " is nearby",
      "Find My showed a friend in your area. Distance unknown.",
    ],
    arrival: [
      hideNames ? "Time for a hangout" : "Make plans with " + name + "?",
      "Someone on your arrival list is based in this area.",
    ],
    hangout: [
      hideNames ? "Time for a hangout" : "Hang out with " + name + "?",
      "Someone you want to see often is in your city.",
    ],
  }[alert.kind];
  const host =
    device.environment === "development"
      ? "api.sandbox.push.apple.com"
      : "api.push.apple.com";
  const response = await transport(
    "https://" + host + "/3/device/" + device.token,
    {
      method: "POST",
      redirect: "manual",
      headers: {
        authorization: "bearer " + (await provider(env.APNS)),
        "apns-topic": topic,
        "apns-push-type": "alert",
        "apns-priority": "10",
        "apns-expiration": "0",
      },
      body: JSON.stringify({
        aps: { alert: { title, body }, sound: "default" },
      }),
    },
  );
  await response.body?.cancel();
  return response.status;
}
