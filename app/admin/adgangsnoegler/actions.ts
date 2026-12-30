"use server";

import type { RegistrationResponseJSON } from "@simplewebauthn/server";
import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { freshAdminLoginPath, requireAdminSession } from "src/admin/auth";
import {
  managedRegistrationOptions,
  registerManagedPasskey,
  removeAdminPasskey,
  renameAdminPasskey,
} from "src/admin/passkeys";

export async function beginRegistration() {
  return managedRegistrationOptions(await requireAdminSession());
}

export async function finishRegistration(
  response: RegistrationResponseJSON,
  name: string,
) {
  const added = await registerManagedPasskey(
    await requireAdminSession(),
    response,
    name,
  );
  if (added) revalidatePath("/admin");
  return added;
}

export async function renamePasskey(id: string, name: string) {
  const changed = await renameAdminPasskey(
    await requireAdminSession(),
    id,
    name,
  );
  if (changed) revalidatePath("/admin");
  return changed;
}

export async function removePasskey(id: string) {
  const session = await requireAdminSession();
  const result = await removeAdminPasskey(session, id);
  if (result === "removed") {
    if (id === session.credentialId) redirect(freshAdminLoginPath);
    revalidatePath("/admin");
  }
  return result;
}
