import { createHash, createHmac, timingSafeEqual } from "node:crypto";

export function safeEqual(actual: string | null | undefined, expected: string) {
  if (typeof actual !== "string") return false;
  const digest = (value: string) => createHash("sha256").update(value).digest();
  return timingSafeEqual(digest(actual), digest(expected));
}

export function hasBearerToken(req: Request, secret: string | undefined) {
  if (!secret) throw new Error("API key is not configured");
  return safeEqual(req.headers.get("Authorization"), `Bearer ${secret}`);
}

export function hasValidHmacSha256(
  body: string,
  signature: string | null,
  secrets: string[],
) {
  return secrets.some((secret) =>
    safeEqual(
      signature?.toLowerCase(),
      createHmac("sha256", secret).update(body).digest("hex"),
    ),
  );
}
