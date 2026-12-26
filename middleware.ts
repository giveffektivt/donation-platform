import { NextResponse } from "next/server";
import type { NextRequest } from "next/server";
import Cors from "cors";

export async function middleware(request: NextRequest) {
  const path = request.nextUrl.pathname.replace(/\/+$/, "");
  if (path === "/admin" || path.startsWith("/admin/")) {
    const response = NextResponse.next();
    response.headers.set("Cache-Control", "private, no-store");
    response.headers.set(
      "Content-Security-Policy",
      "frame-ancestors 'none'; base-uri 'self'",
    );
    response.headers.set("Referrer-Policy", "no-referrer");
    response.headers.set("X-Robots-Tag", "noindex, nofollow");
    return response;
  }
  const headers = await executeCors(request);
  const response = NextResponse.next();
  for (const [key, value] of headers.entries()) {
    response.headers.set(key, value);
  }
  return response;
}

async function executeCors(request: NextRequest): Promise<Headers> {
  const mockRequest = {
    method: request.method,
    headers: Object.fromEntries(request.headers.entries()),
  };

  return new Promise((resolve, reject) => {
    const headers = new Headers();
    const mockResponse = {
      getHeader: (key: string) => headers.get(key),
      setHeader: (key: string, value: string) => headers.set(key, value),
      end: () => resolve(headers),
    };

    Cors({
      origin:
        process.env.VERCEL_ENV === "production"
          ? ["https://giveffektivt.dk"]
          : "*",
    })(mockRequest, mockResponse, (error) =>
      error ? reject(error) : resolve(headers),
    );
  });
}
