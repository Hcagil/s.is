// test/edge/action_token_keys_test.ts
import { assertEquals } from "jsr:@std/assert@1";
import { signActionToken, verifyActionToken, ActionClaims } from "../../supabase/functions/_shared/action_token.ts";

const nowSeconds = Math.floor(Date.now() / 1000);
const fixture: ActionClaims = {
  u: "u1",
  c: "c1",
  d: "d1",
  a: ["mark_read"],
  e: nowSeconds + 600,
};

const keys = {
  new: "key-new-aaaa",
  old: "key-old-bbbb",
  other: "key-other-cccc",
};

Deno.test("keys: single correct key verifies token", async () => {
  const token = await signActionToken(fixture, keys.new);
  const claims = await verifyActionToken(token, keys.new);
  assertEquals(claims, fixture);
});

Deno.test("keys: list with correct key second verifies token", async () => {
  const token = await signActionToken(fixture, keys.new);
  const claims = await verifyActionToken(token, [keys.old, keys.new]);
  assertEquals(claims, fixture);
});

Deno.test("keys: list with correct key first verifies token", async () => {
  const token = await signActionToken(fixture, keys.new);
  const claims = await verifyActionToken(token, [keys.new, keys.old]);
  assertEquals(claims, fixture);
});

Deno.test("keys: list without correct key returns null", async () => {
  const token = await signActionToken(fixture, keys.new);
  const claims = await verifyActionToken(token, [keys.old, keys.other]);
  assertEquals(claims, null);
});

Deno.test("keys: single wrong key returns null", async () => {
  const token = await signActionToken(fixture, keys.new);
  const claims = await verifyActionToken(token, keys.other);
  assertEquals(claims, null);
});

Deno.test("keys: list with empty string and correct key verifies token", async () => {
  const token = await signActionToken(fixture, keys.new);
  const claims = await verifyActionToken(token, ["", keys.new]);
  assertEquals(claims, fixture);
});

Deno.test("keys: empty key list or single empty string returns null", async () => {
  const token = await signActionToken(fixture, keys.new);
  const claims1 = await verifyActionToken(token, [""]);
  const claims2 = await verifyActionToken(token, "");
  const claims3 = await verifyActionToken(token, []);
  assertEquals(claims1, null);
  assertEquals(claims2, null);
  assertEquals(claims3, null);
});

Deno.test("keys: expired token returns null", async () => {
  const expired: ActionClaims = { ...fixture, e: nowSeconds - 10 };
  const token = await signActionToken(expired, keys.new);
  const claims = await verifyActionToken(token, keys.new, nowSeconds);
  assertEquals(claims, null);
});

Deno.test("keys: tampered signature returns null", async () => {
  const token = await signActionToken(fixture, keys.new);
  const [v, p, s] = token.split(".");
  const tampered = [v, p, (s[0] === "A" ? "B" : "A") + s.slice(1)].join(".");
  const claims = await verifyActionToken(tampered, keys.new);
  assertEquals(claims, null);
});
