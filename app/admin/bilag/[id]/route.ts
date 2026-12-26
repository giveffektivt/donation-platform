import { requireAdmin } from "src/admin/auth";
import { dbExecuteInTransaction } from "src/db/client";
import { pdf, voucher } from "src/admin/accounting";
import { InputError } from "src/admin/import";

export async function GET(
  _: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  await requireAdmin();
  const { id } = await params;
  if (!/^\d{1,18}$/.test(id)) return new Response(null, { status: 404 });
  try {
    const data = await dbExecuteInTransaction((db) => voucher(db, id));
    return new Response(new Uint8Array(await pdf(data)), {
      headers: {
        "Content-Type": "application/pdf",
        "Content-Disposition": `inline; filename="bankbilag-${id}.pdf"`,
        "Cache-Control": "private, no-store",
      },
    });
  } catch (e) {
    if (e instanceof InputError)
      return new Response(e.message, { status: 404 });
    throw e;
  }
}
