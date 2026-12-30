import { randomBytes } from "node:crypto";
import { afterEach, beforeEach, expect, test, vi } from "vitest";
import { adminTokenHash } from "src/admin/access";
import { callback, completeAdminLogin, login, requireAdmin, requireAdminPasskeyPage, requireAdminSession, requirePendingAdmin } from "src/admin/auth";

const { requestCookies, idToken, query } = vi.hoisted(() => ({
  requestCookies: new Map<string, { value: string }>(),
  idToken: { sub: "auth0|finance", nonce: "" },
  query: vi.fn(),
}));
vi.mock("src/db/client", () => ({
  dbExecuteInTransaction: (run: (db: { query: typeof query }) => unknown) => run({ query }),
}));
vi.mock("next/headers", () => ({
  cookies: async () => ({
    get: (name: string) => requestCookies.get(name),
    set: (name: string, value: string) => requestCookies.set(name, { value }),
  }),
}));
vi.mock("next/navigation", () => ({
  redirect: (path: string) => {
    throw new Error(path);
  },
}));
vi.mock("jose", async (importOriginal) => {
  const jose = await importOriginal<typeof import("jose")>();
  return {
    ...jose,
    jwtVerify: vi.fn((token, key, options) =>
      token === "test-id-token" ? Promise.resolve({ payload: idToken }) : jose.jwtVerify(token, key, options),
    ),
  };
});

const base = "https://admin.example.org";
const issuer = "https://accounts.example.org";

beforeEach(() => {
  vi.stubEnv("ADMIN_BASE_URL", base);
  vi.stubEnv("AUTH0_ISSUER_BASE_URL", issuer);
  vi.stubEnv("ADMIN_AUTH0_CLIENT_ID", "test-client");
  vi.stubEnv("ADMIN_AUTH0_CLIENT_SECRET", "test-secret");
  vi.stubEnv("ADMIN_SESSION_SECRET", "test session secret that is at least 32 characters");
  vi.stubEnv("ADMIN_AUTH0_SUBJECTS", idToken.sub);
});
afterEach(() => {
  requestCookies.clear();
  query.mockReset();
  vi.useRealTimers();
  vi.unstubAllEnvs();
  vi.unstubAllGlobals();
});

function authorizeUrl(path = "/admin/login") {
  return login(new Request(`${base}${path}`)).then(
    () => {
      throw new Error("Expected an Auth0 redirect");
    },
    (error: Error) => new URL(error.message),
  );
}

async function finishEmailLogin() {
  const authorize = await authorizeUrl();
  idToken.nonce = authorize.searchParams.get("nonce")!;
  const state = authorize.searchParams.get("state")!;
  vi.stubGlobal("fetch", vi.fn().mockResolvedValue(Response.json({ id_token: "test-id-token" })));

  await expect(callback(new Request(`${base}/admin/callback?code=ok&state=${state}`))).rejects.toThrow(/^\/admin\/adgang$/);
}

test("an allowed Auth0 callback opens only the passkey step, never admin access", async () => {
  await expect(requirePendingAdmin()).rejects.toThrow("/admin/login?prompt=login");
  await finishEmailLogin();
  await expect(requirePendingAdmin()).resolves.toMatchObject({ subject: idToken.sub });
  await expect(requireAdminSession()).rejects.toThrow(/^\/admin\/adgang$/);

  vi.stubEnv("ADMIN_AUTH0_SUBJECTS", "auth0|someone-else");
  await expect(requirePendingAdmin()).rejects.toThrow("/admin/login?prompt=login");
  await expect(requireAdmin()).rejects.toThrow(/^\/admin\/login$/);
});

test("an expired passkey step sends the admin back to a fresh Auth0 login", async () => {
  vi.useFakeTimers({ toFake: ["Date"] });
  await finishEmailLogin();
  vi.setSystemTime(Date.now() + 10 * 60 * 1000);

  const destination = await requirePendingAdmin().then(
    () => {
      throw new Error("Expected the passkey step to expire");
    },
    (error: Error) => error.message,
  );
  const authorize = await authorizeUrl(destination);
  expect(authorize.origin).toBe(issuer);
  expect(authorize.searchParams.get("prompt")).toBe("login");
});

test("a verified passkey lands in admin even if the passkey page is rendered again", async () => {
  await finishEmailLogin();
  const token = randomBytes(32).toString("base64url");
  const hash = adminTokenHash(token);
  query.mockImplementation(async (_sql: string, [lookup]: Buffer[]) => ({
    rows: hash.equals(lookup) ? [{ subject: idToken.sub, credential_id: "key-1" }] : [],
  }));

  await expect(completeAdminLogin({ token, maxAge: 86400 })).rejects.toThrow(/^\/admin$/);
  await expect(requireAdminPasskeyPage()).rejects.toThrow(/^\/admin$/);
  await expect(requireAdminSession()).resolves.toEqual({
    subject: idToken.sub,
    credentialId: "key-1",
    tokenHash: hash,
  });
});

test("pre-passkey cookies do not authorize a protected route after deployment", async () => {
  const { SignJWT } = await import("jose");
  const secret = new TextEncoder().encode(process.env.ADMIN_SESSION_SECRET);
  const legacySession = await new SignJWT({ sub: idToken.sub })
    .setProtectedHeader({ alg: "HS256" })
    .setAudience("admin-session")
    .setExpirationTime("1h")
    .sign(secret);
  requestCookies.set("admin-session", { value: legacySession });
  requestCookies.set("admin-access", { value: "previous shared-password cookie" });
  await expect(requireAdmin()).rejects.toThrow(/^\/admin\/login$/);
});
