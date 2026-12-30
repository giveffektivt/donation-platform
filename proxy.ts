import { NextResponse } from "next/server";
import type { NextRequest } from "next/server";

const productionOrigins = ["https://giveffektivt.dk"];

export function proxy(request: NextRequest) {
  const path = request.nextUrl.pathname.replace(/\/+$/, "");
  if (path === "/admin" || path.startsWith("/admin/")) {
    const response = NextResponse.next();
    response.headers.set("Cache-Control", "private, no-store");
    response.headers.set(
      "Content-Security-Policy",
      "frame-ancestors 'none'; base-uri 'self'; object-src 'none'",
    );
    response.headers.set("Cross-Origin-Opener-Policy", "same-origin");
    response.headers.set("Referrer-Policy", "no-referrer");
    response.headers.set("X-Content-Type-Options", "nosniff");
    response.headers.set("X-Frame-Options", "DENY");
    response.headers.set("X-Robots-Tag", "noindex, nofollow");
    return response;
  }

  const headers = corsHeaders(request);
  const preflight =
    request.method === "OPTIONS" &&
    request.headers.has("Access-Control-Request-Method");
  const response = preflight
    ? new NextResponse(null, { status: 204 })
    : NextResponse.next();
  for (const [key, value] of headers) {
    response.headers.set(key, value);
  }
  response.headers.set("X-Content-Type-Options", "nosniff");
  return response;
}

function corsHeaders(request: NextRequest) {
  const headers = new Headers();
  if (process.env.VERCEL_ENV === "production") {
    const origin = request.headers.get("Origin");
    if (origin && productionOrigins.includes(origin)) {
      headers.set("Access-Control-Allow-Origin", origin);
    }
    headers.set("Vary", "Origin");
  } else {
    headers.set("Access-Control-Allow-Origin", "*");
  }
  if (request.method === "OPTIONS") {
    headers.set(
      "Access-Control-Allow-Methods",
      "GET,HEAD,PUT,PATCH,POST,DELETE",
    );
    const requested = request.headers.get("Access-Control-Request-Headers");
    if (requested) {
      headers.set("Access-Control-Allow-Headers", requested);
      headers.append("Vary", "Access-Control-Request-Headers");
    }
  }
  return headers;
}
