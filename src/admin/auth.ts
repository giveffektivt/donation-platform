import { cookies } from "next/headers";
import { redirect } from "next/navigation";
import { createRemoteJWKSet, jwtVerify, SignJWT } from "jose";
import { createHash, randomBytes } from "node:crypto";

const session = "admin-session";
const flow = "admin-login";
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
async function save(name: string, sub: string, maxAge: number) {
  const { base, key } = config();
  const token = await new SignJWT({ sub })
    .setProtectedHeader({ alg: "HS256" })
    .setAudience(name)
    .setIssuedAt()
    .setExpirationTime(`${maxAge}s`)
    .sign(key);
  (await cookies()).set(name, token, {
    path: "/admin",
    httpOnly: true,
    secure: base.startsWith("https:"),
    sameSite: "lax",
    maxAge,
  });
}
async function read(name: string) {
  const value = (await cookies()).get(name)?.value;
  if (!value) return;
  const verified = await jwtVerify(value, config().key, {
    algorithms: ["HS256"],
    audience: name,
    requiredClaims: ["exp", "sub"],
  }).catch(() => null);
  return verified?.payload.sub;
}
export async function requireAdmin() {
  const sub = await read(session);
  if (!allowed(sub)) redirect("/admin/login");
}
export async function login() {
  const { issuer, client_id, redirect_uri } = config();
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
  redirect(`${issuer}authorize?${params}`);
}
export async function callback(req: Request) {
  const { issuer, client_id, secret, redirect_uri } = config();
  const params = new URL(req.url).searchParams;
  const [state, nonce, code_verifier] = ((await read(flow)) ?? "").split(".");
  await save(flow, "", 0);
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
        await save(session, result.payload.sub!, 8 * 3600);
        redirect("/admin");
      }
    }
  }
  return new Response("Adgang nægtet. Kontakt en administrator.", {
    status: 403,
  });
}
export async function logout() {
  const { base, issuer, client_id } = config();
  await save(session, "", 0);
  redirect(
    `${issuer}v2/logout?${new URLSearchParams({ client_id, returnTo: new URL("/admin/logget-ud", base).href })}`,
  );
}
