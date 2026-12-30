import { cookies } from "next/headers";
import { redirect } from "next/navigation";
import { createRemoteJWKSet, jwtVerify, SignJWT } from "jose";
import { createHash, randomBytes } from "node:crypto";
import {
  adminAccessPath,
  adminCookieOptions,
  adminSessionCookie,
  clearAdminSession,
  readAdminSession,
  type AdminSession,
} from "./access";

const flow = "admin-login";
const pending = "admin-passkey-pending";
export const freshAdminLoginPath = "/admin/login?prompt=login";
const random = () => randomBytes(32).toString("base64url");
function config() {
  const {
    ADMIN_BASE_URL: base,
    AUTH0_ISSUER_BASE_URL: domain,
    ADMIN_AUTH0_CLIENT_ID: client_id,
    ADMIN_AUTH0_CLIENT_SECRET: secret,
    ADMIN_SESSION_SECRET: key,
  } = process.env;
  if (!base || !domain || !client_id || !secret || !key || key.length < 32)
    throw new Error("Admin-login er ikke konfigureret.");
  return {
    issuer: new URL("/", domain).href,
    base,
    client_id,
    secret,
    key: new TextEncoder().encode(key),
    redirect_uri: new URL("/admin/callback", base).href,
  };
}
function allowed(sub?: string) {
  return (
    !!sub &&
    process.env.ADMIN_AUTH0_SUBJECTS?.split(",").some((s) => s.trim() === sub)
  );
}
async function save(name: string, sub: string, maxAge: number, jti?: string) {
  const { base, key } = config();
  const token = await new SignJWT({ sub, jti })
    .setProtectedHeader({ alg: "HS256" })
    .setAudience(name)
    .setIssuedAt()
    .setExpirationTime(`${maxAge}s`)
    .sign(key);
  (await cookies()).set(name, token, { ...adminCookieOptions(base), maxAge });
}
async function clear(name: string, base: string) {
  (await cookies()).set(name, "", { ...adminCookieOptions(base), maxAge: 0 });
}
async function read(name: string) {
  const value = (await cookies()).get(name)?.value;
  if (!value) return;
  const verified = await jwtVerify(value, config().key, {
    algorithms: ["HS256"],
    audience: name,
    requiredClaims: ["exp", "sub"],
  }).catch(() => null);
  return verified?.payload;
}
async function pendingAdmin() {
  const login = await read(pending);
  if (login?.sub && login.jti && login.exp && allowed(login.sub)) {
    return {
      subject: login.sub,
      loginId: login.jti,
      expiresAt: login.exp * 1000,
    };
  }
}
export async function requirePendingAdmin() {
  const login = await pendingAdmin();
  if (!login) redirect(freshAdminLoginPath);
  return login;
}
export async function requireAdminPasskeyPage() {
  if (allowed((await readAdminSession())?.subject)) redirect("/admin");
  return requirePendingAdmin();
}
export async function requireAdminSession(): Promise<AdminSession> {
  const session = await readAdminSession();
  if (session && allowed(session.subject)) return session;
  redirect((await pendingAdmin()) ? adminAccessPath : "/admin/login");
}
export async function requireAdmin() {
  await requireAdminSession();
}
export async function completeAdminLogin({
  token,
  maxAge,
}: {
  token: string;
  maxAge: number;
}) {
  const { base } = config();
  await clear(pending, base);
  (await cookies()).set(adminSessionCookie, token, {
    ...adminCookieOptions(base),
    maxAge,
  });
  redirect("/admin");
}
export async function login(req: Request) {
  const { base, issuer, client_id, redirect_uri } = config();
  await clear(pending, base);
  const state = random(),
    nonce = random(),
    verifier = random();
  await save(flow, [state, nonce, verifier].join("."), 600);
  const params = new URLSearchParams({
    response_type: "code",
    client_id,
    redirect_uri,
    scope: "openid",
    state,
    nonce,
    code_challenge_method: "S256",
    code_challenge: createHash("sha256").update(verifier).digest("base64url"),
  });
  if (new URL(req.url).searchParams.get("prompt") === "login") {
    params.set("prompt", "login");
  }
  redirect(`${issuer}authorize?${params}`);
}
export async function callback(req: Request) {
  const { base, issuer, client_id, secret, redirect_uri } = config();
  const params = new URL(req.url).searchParams;
  const [state, nonce, code_verifier] = ((await read(flow))?.sub ?? "").split(
    ".",
  );
  await clear(flow, base);
  const code = params.get("code");
  if (code && state && state === params.get("state")) {
    const response = await fetch(`${issuer}oauth/token`, {
      method: "POST",
      body: new URLSearchParams({
        grant_type: "authorization_code",
        code,
        code_verifier,
        client_id,
        client_secret: secret,
        redirect_uri,
      }),
      redirect: "error",
      cache: "no-store",
    });
    if (response.ok) {
      const { id_token } = await response.json();
      const keys = createRemoteJWKSet(new URL(".well-known/jwks.json", issuer));
      const result = await jwtVerify(id_token, keys, {
        issuer,
        audience: client_id,
        algorithms: ["RS256"],
        requiredClaims: ["sub", "exp", "iat", "nonce"],
      }).catch(() => null);
      if (result?.payload.nonce === nonce && allowed(result.payload.sub)) {
        await clearAdminSession(base);
        await save(pending, result.payload.sub!, 600, random());
        redirect(adminAccessPath);
      }
    }
  }
  return new Response("Adgang nægtet. Kontakt en administrator.", {
    status: 403,
  });
}
export async function logout() {
  const { base, issuer, client_id } = config();
  await clearAdminSession(base);
  await clear(pending, base);
  await clear(flow, base);
  redirect(
    `${issuer}v2/logout?${new URLSearchParams({ client_id, returnTo: new URL("/admin/logget-ud", base).href })}`,
  );
}
