import { randomBytes, randomUUID } from "node:crypto";
import { expect, test } from "vitest";
import { adminTokenHash, createAdminSession } from "src/admin/access";
import { adminRegistrationOptions, removeAdminPasskey } from "src/admin/passkeys";
import { dbExecuteInTransaction } from "src/db/client";

async function adminWithPasskeys(count: number) {
  const subject = `auth0|${randomUUID()}`;
  const ids = Array.from({ length: count }, () => randomUUID());
  return dbExecuteInTransaction(async (db) => {
    for (const id of ids) {
      await db.query("insert into admin_passkey (id, subject, public_key, counter) values ($1, $2, $3, 0)", [id, subject, Buffer.from([1])]);
    }
    const { token } = await createAdminSession(db, ids[0]);
    return { subject, ids, credentialId: ids[0], tokenHash: adminTokenHash(token) };
  });
}

test("an enrollment code cannot add a key for an account that already has one", async () => {
  const { subject } = await adminWithPasskeys(1);
  const code = randomBytes(32).toString("base64url");
  await dbExecuteInTransaction((db) =>
    db.query("insert into admin_passkey_enrollment (subject, token_hash, expires_at) values ($1, $2, now() + interval '1 minute')", [
      subject,
      adminTokenHash(code),
    ]),
  );
  await expect(adminRegistrationOptions({ subject, loginId: randomUUID() }, code)).resolves.toBeNull();
});

test("removing a key cannot change another admin's credentials", async () => {
  const admin = await adminWithPasskeys(2);
  const other = await adminWithPasskeys(2);
  await expect(removeAdminPasskey(admin, other.ids[1])).resolves.toBe("unavailable");
  await expect(removeAdminPasskey(other, other.ids[1])).resolves.toBe("removed");
});

test("simultaneous removals cannot leave an admin without a passkey", async () => {
  const admin = await adminWithPasskeys(2);
  const results = await Promise.all(admin.ids.map((id) => removeAdminPasskey(admin, id)));
  expect(results.filter((result) => result === "removed")).toHaveLength(1);
  const { rows } = await dbExecuteInTransaction((db) => db.query("select id from admin_passkey where subject = $1", [admin.subject]));
  expect(rows).toHaveLength(1);
});
