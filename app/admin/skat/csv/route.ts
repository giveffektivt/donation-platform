import { requireAdmin } from "src/admin/auth";
import { skatDraft, taxCsv } from "src/admin/skat";
import { dbExecuteInTransaction } from "src/db/client";

export const dynamic = "force-dynamic";

export async function GET(request: Request) {
  await requireAdmin();
  const id = new URL(request.url).searchParams.get("id") ?? "";
  const draft = await dbExecuteInTransaction((db) => skatDraft(db, id));
  if (!draft) return new Response("CSV-filen findes ikke længere.", { status: 404 });
  const suffix = draft.rows[0]?.rettekode === 1 ? "-rettelse" : "";
  return new Response(taxCsv(draft), {
    headers: {
      "Content-Type": "text/csv; charset=utf-8",
      "Content-Disposition": `attachment; filename="skat-${draft.year}${suffix}.csv"`,
      "Cache-Control": "private, no-store",
    },
  });
}
