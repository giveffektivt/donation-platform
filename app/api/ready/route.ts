import { Client } from "pg";

export const dynamic = "force-dynamic";

export async function GET() {
  const db = new Client({ connectionTimeoutMillis: 1200, query_timeout: 1200 });
  try {
    await db.connect();
    await db.query("SELECT 1 FROM donation LIMIT 0");
    return Response.json({ ok: 1 });
  } catch {
    return Response.json({ ok: 0 }, { status: 503 });
  } finally {
    await db.end().catch(() => undefined);
  }
}
