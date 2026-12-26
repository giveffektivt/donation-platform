"use server";

import type {
  AuthenticationResponseJSON,
  RegistrationResponseJSON,
} from "@simplewebauthn/server";
import { completeAdminLogin, requirePendingAdmin } from "src/admin/auth";
import {
  adminAuthenticationOptions,
  adminRegistrationOptions,
  authenticateAdminPasskey,
  registerAdminPasskey,
} from "src/admin/passkeys";

export async function beginAuthentication() {
  return adminAuthenticationOptions(await requirePendingAdmin());
}

export async function finishAuthentication(
  response: AuthenticationResponseJSON,
) {
  const session = await authenticateAdminPasskey(
    await requirePendingAdmin(),
    response,
  );
  if (!session) return false;
  return completeAdminLogin(session);
}

export async function beginRegistration(enrollmentCode: string) {
  return adminRegistrationOptions(await requirePendingAdmin(), enrollmentCode);
}

export async function finishRegistration(response: RegistrationResponseJSON) {
  return registerAdminPasskey(await requirePendingAdmin(), response);
}
