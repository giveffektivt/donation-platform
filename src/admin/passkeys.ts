import {
  generateAuthenticationOptions,
  generateRegistrationOptions,
  verifyAuthenticationResponse,
  verifyRegistrationResponse,
  type AuthenticationResponseJSON,
  type RegistrationResponseJSON,
} from "@simplewebauthn/server";
import { dbExecuteInTransaction } from "src/db/client";
import { adminTokenHash, createAdminSession } from "./access";

type Login = { subject: string; loginId: string };

function adminRelyingParty() {
  const url = new URL(process.env.ADMIN_BASE_URL!);
  return { rpID: url.hostname, origin: url.origin };
}

async function credentials(subject: string) {
  return dbExecuteInTransaction(async (db) => {
    const { rows } = await db.query<{ id: string }>(
      "select id from admin_passkey where subject = $1",
      [subject],
    );
    return rows;
  });
}

export async function hasAdminPasskeys(subject: string) {
  return (await credentials(subject)).length > 0;
}

async function saveChallenge(
  loginId: string,
  challenge: string,
  enrollmentHash: Buffer | null,
) {
  await dbExecuteInTransaction(async (db) => {
    await db.query(
      "delete from admin_passkey_challenge where expires_at <= now()",
    );
    await db.query(
      `insert into admin_passkey_challenge (login_id, challenge, enrollment_hash, expires_at)
       values ($1, $2, $3, now() + interval '5 minutes')
       on conflict (login_id) do update set challenge = excluded.challenge,
         enrollment_hash = excluded.enrollment_hash, expires_at = excluded.expires_at`,
      [loginId, challenge, enrollmentHash],
    );
  });
}

async function takeChallenge(loginId: string, enrollment: boolean) {
  return dbExecuteInTransaction(async (db) => {
    const { rows } = await db.query<{
      challenge: string;
      enrollment_hash: Buffer | null;
    }>(
      `delete from admin_passkey_challenge
       where login_id = $1 and expires_at > now() and (enrollment_hash is not null) = $2
       returning challenge, enrollment_hash`,
      [loginId, enrollment],
    );
    return rows[0];
  });
}

export async function adminAuthenticationOptions({ subject, loginId }: Login) {
  const allowCredentials = await credentials(subject);
  if (!allowCredentials.length) return null;
  const options = await generateAuthenticationOptions({
    rpID: adminRelyingParty().rpID,
    allowCredentials,
    userVerification: "required",
    timeout: 120_000,
  });
  await saveChallenge(loginId, options.challenge, null);
  return options;
}

export async function adminRegistrationOptions(
  { subject, loginId }: Login,
  enrollmentCode: string,
) {
  if (
    typeof enrollmentCode !== "string" ||
    !/^[A-Za-z0-9_-]{43}$/.test(enrollmentCode)
  )
    return null;
  const hash = adminTokenHash(enrollmentCode);
  const valid = await dbExecuteInTransaction(async (db) => {
    const { rows } = await db.query(
      "select 1 from admin_passkey_enrollment where subject = $1 and token_hash = $2 and expires_at > now()",
      [subject, hash],
    );
    return rows.length > 0;
  });
  if (!valid) return null;
  const options = await generateRegistrationOptions({
    rpName: "Giv Effektivt Administration",
    rpID: adminRelyingParty().rpID,
    userName: subject,
    userID: Uint8Array.from(adminTokenHash(subject)),
    attestationType: "none",
    authenticatorSelection: {
      residentKey: "preferred",
      userVerification: "required",
    },
    excludeCredentials: await credentials(subject),
    timeout: 120_000,
  });
  await saveChallenge(loginId, options.challenge, hash);
  return options;
}

export async function registerAdminPasskey(
  { subject, loginId }: Login,
  response: RegistrationResponseJSON,
) {
  const challenge = await takeChallenge(loginId, true);
  if (!challenge?.enrollment_hash) return false;
  const { rpID, origin } = adminRelyingParty();
  const result = await verifyRegistrationResponse({
    response,
    expectedChallenge: challenge.challenge,
    expectedOrigin: origin,
    expectedRPID: rpID,
    requireUserVerification: true,
  }).catch(() => null);
  if (!result?.verified || !result.registrationInfo) return false;
  const { id, publicKey, counter } = result.registrationInfo.credential;
  return dbExecuteInTransaction(async (db) => {
    const grant = await db.query(
      "delete from admin_passkey_enrollment where subject = $1 and token_hash = $2 and expires_at > now() returning subject",
      [subject, challenge.enrollment_hash],
    );
    if (!grant.rowCount) return false;
    const inserted = await db.query(
      "insert into admin_passkey (id, subject, public_key, counter) values ($1, $2, $3, $4) on conflict (id) do nothing",
      [id, subject, Buffer.from(publicKey), counter],
    );
    return !!inserted.rowCount;
  });
}

export async function authenticateAdminPasskey(
  { subject, loginId }: Login,
  response: AuthenticationResponseJSON,
) {
  if (typeof response?.id !== "string" || response.id.length > 1366)
    return null;
  const challenge = await takeChallenge(loginId, false);
  if (!challenge) return null;
  const { rpID, origin } = adminRelyingParty();
  return dbExecuteInTransaction(async (db) => {
    const { rows } = await db.query<{
      id: string;
      public_key: Buffer;
      counter: string;
    }>(
      "select id, public_key, counter from admin_passkey where id = $1 and subject = $2 for update",
      [response.id, subject],
    );
    const key = rows[0];
    if (!key) return null;
    const result = await verifyAuthenticationResponse({
      response,
      expectedChallenge: challenge.challenge,
      expectedOrigin: origin,
      expectedRPID: rpID,
      requireUserVerification: true,
      credential: {
        id: key.id,
        publicKey: Uint8Array.from(key.public_key),
        counter: Number(key.counter),
      },
    }).catch(() => null);
    if (!result?.verified) return null;
    await db.query("update admin_passkey set counter = $1 where id = $2", [
      result.authenticationInfo.newCounter,
      key.id,
    ]);
    return createAdminSession(db, key.id);
  });
}
