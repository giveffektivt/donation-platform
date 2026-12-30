import { createRemoteJWKSet, jwtVerify, type JWTPayload } from "jose";

let keys: ReturnType<typeof createRemoteJWKSet> | undefined;

function issuer() {
  return new URL("/", process.env.AUTH0_ISSUER_BASE_URL).href;
}

function jwks() {
  keys ??= createRemoteJWKSet(new URL(".well-known/jwks.json", issuer()));
  return keys;
}

export async function verifyJwtBearerToken(
  authHeader: string | null,
): Promise<JWTPayload | null> {
  if (!authHeader?.startsWith("Bearer ")) {
    return null;
  }
  const audience = process.env.AUTH0_AUDIENCE;
  const claim = process.env.AUTH0_EMAIL_CLAIM;
  if (!audience || !claim) {
    throw new Error("Auth0 donor login is not configured");
  }
  const result = await jwtVerify(authHeader.slice(7), jwks(), {
    issuer: issuer(),
    audience,
    algorithms: ["RS256"],
    requiredClaims: ["exp", "sub"],
  }).catch(() => null);
  const email = result?.payload[claim];
  return typeof email === "string" && email.length > 0 ? result!.payload : null;
}
