// Supply installation-specific IDs at deployment, never as mobile client config.
import { unlink } from "node:fs/promises";
const { CIRCLE_D1_ID, RUNNER_TEMP, CIRCLE_CONFIG, CIRCLE_READER, APNS } =
  process.env;
if (!CIRCLE_D1_ID || !RUNNER_TEMP || !CIRCLE_CONFIG || !CIRCLE_READER || !APNS)
  throw Error("Incomplete Circle configuration");
const config = await Bun.file("cloud/wrangler.jsonc").json();
config.assets.directory = RUNNER_TEMP + "/assets";
config.d1_databases[0].database_id = CIRCLE_D1_ID;
const path = "cloud/wrangler.ci.json";
await Bun.write(path, JSON.stringify(config));
async function wrangler(args, stdin = "ignore") {
  const proc = Bun.spawn(
    ["bunx", "wrangler@4.173.1", ...args, "--config", path],
    { stdin, stdout: "inherit", stderr: "inherit" },
  );
  if (await proc.exited) throw Error("Cloud deployment failed");
}
try {
  await wrangler(
    ["secret", "bulk"],
    new Blob([JSON.stringify({ CIRCLE_CONFIG, CIRCLE_READER, APNS })]),
  );
  await wrangler(["deploy"]);
} finally {
  await unlink(path);
}
