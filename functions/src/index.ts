import { initializeApp } from "firebase-admin/app";
import { getAuth } from "firebase-admin/auth";
import { FieldPath, FieldValue, getFirestore, Timestamp } from "firebase-admin/firestore";
import { getStorage } from "firebase-admin/storage";
import { defineInt } from "firebase-functions/params";
import { logger } from "firebase-functions";
import { onDocumentWritten } from "firebase-functions/v2/firestore";
import { onObjectDeleted, onObjectFinalized } from "firebase-functions/v2/storage";
import { HttpsError, onCall } from "firebase-functions/v2/https";

initializeApp();

const firestore = getFirestore();
const functionRegion = "europe-west1";
const auditRetentionDays = defineInt("AUDIT_RETENTION_DAYS", { default: 180 });
const deletionMarkerRetentionDays = 7;
const recentAuthenticationWindowSeconds = 5 * 60;

type AuditAction = "CREATE" | "UPDATE" | "DELETE";

function actionFor(beforeExists: boolean, afterExists: boolean): AuditAction | null {
  if (!beforeExists && afterExists) return "CREATE";
  if (beforeExists && afterExists) return "UPDATE";
  if (beforeExists && !afterExists) return "DELETE";
  return null;
}

function ownerForData(before: Record<string, unknown> | undefined, after: Record<string, unknown> | undefined): string | null {
  const owner = after?.userId ?? before?.userId ?? after?.uid ?? before?.uid;
  return typeof owner === "string" && owner.length > 0 ? owner : null;
}

async function deletionIsMarked(uid: string): Promise<boolean> {
  const marker = await firestore.collection("accountDeletionMarkers").doc(uid).get();
  return marker.data()?.status === "in_progress";
}

async function writeAuditEvent(input: {
  eventId: string;
  uid: string;
  entityType: string;
  entityId: string;
  action: AuditAction;
  eventTime: string;
  initialHealthConsent?: boolean;
}): Promise<void> {
  if (await deletionIsMarked(input.uid)) return;

  const retentionDays = Math.min(730, Math.max(30, auditRetentionDays.value()));
  const eventAt = Timestamp.fromDate(new Date(input.eventTime));
  const expiresAt = Timestamp.fromMillis(eventAt.toMillis() + retentionDays * 24 * 60 * 60 * 1000);
  const eventRef = firestore.collection("users").doc(input.uid)
    .collection("auditEvents").doc(input.eventId);

  try {
    await eventRef.create({
      eventId: input.eventId,
      ownerUid: input.uid,
      entityType: input.entityType,
      entityId: input.entityId,
      action: input.action,
      eventAt,
      expiresAt,
      schemaVersion: 1,
      ...(input.initialHealthConsent ? {
        consentState: "granted", policyVersion: "2026-10-21"
      } : {})
    });
  } catch (error) {
    const code = (error as { code?: unknown }).code;
    if (code === 6 || code === "already-exists") return;
    throw error;
  }
}

export const auditProfileWrite = onDocumentWritten(
  { document: "users/{uid}", region: functionRegion, retry: true },
  async (event) => {
    const before = event.data?.before;
    const after = event.data?.after;
    if (!before || !after) return;
    const action = actionFor(before.exists, after.exists);
    if (!action) return;

    await writeAuditEvent({
      eventId: event.id,
      uid: event.params.uid,
      entityType: "profile",
      entityId: "current",
      action,
      eventTime: event.time,
      initialHealthConsent: !before.exists && after.exists &&
        !!after.data()?.healthDataConsentAt && !!after.data()?.ageEligibilityConfirmedAt &&
        after.data()?.privacyPolicyVersion === "2026-10-21"
    });
  }
);

export const auditUserRecordWrite = onDocumentWritten(
  { document: "users/{uid}/{collectionId}/{documentId}", region: functionRegion, retry: true },
  async (event) => {
    const collectionId = event.params.collectionId;
    const entityTypes: Record<string, string> = {
      mealPlan: "mealPlan",
      waterRecords: "hydrationRecord",
      shoppingLists: "shoppingList",
      settings: "settings"
    };
    const entityType = entityTypes[collectionId];
    if (!entityType) return;

    const before = event.data?.before;
    const after = event.data?.after;
    if (!before || !after) return;
    const action = actionFor(before.exists, after.exists);
    if (!action) return;

    await writeAuditEvent({
      eventId: event.id,
      uid: event.params.uid,
      entityType,
      entityId: event.params.documentId,
      action,
      eventTime: event.time
    });
  }
);

export const auditRecipeWrite = onDocumentWritten(
  { document: "recipes/{recipeId}", region: functionRegion, retry: true },
  async (event) => {
    const before = event.data?.before;
    const after = event.data?.after;
    if (!before || !after) return;
    const action = actionFor(before.exists, after.exists);
    if (!action) return;
    const uid = ownerForData(before.data(), after.data());
    if (!uid) return; // Shared catalog records, if introduced later, are not user audit entries.

    await writeAuditEvent({
      eventId: event.id,
      uid,
      entityType: "recipe",
      entityId: event.params.recipeId,
      action,
      eventTime: event.time
    });
  }
);

function storageObjectOwnerAndEntity(name: string): { uid: string; entityType: string; entityId: string } | null {
  const profileMatch = /^users\/([^/]+)\/profile\.jpg$/.exec(name);
  if (profileMatch) return { uid: profileMatch[1], entityType: "profileImage", entityId: "profile" };
  const recipeMatch = /^user_recipes\/([^/]+)\/([A-Za-z0-9_-]{1,160})\.jpg$/.exec(name);
  if (recipeMatch) return { uid: recipeMatch[1], entityType: "recipeImage", entityId: recipeMatch[2] };
  return null;
}

function isJPEG(data: Uint8Array): boolean {
  return data.length >= 4 && data[0] === 0xff && data[1] === 0xd8
    && data[data.length - 2] === 0xff && data[data.length - 1] === 0xd9;
}

export const validateAndAuditImageUpload = onObjectFinalized(
  { region: functionRegion, retry: true },
  async (event) => {
    const object = event.data;
    const target = object.name ? storageObjectOwnerAndEntity(object.name) : null;
    if (!target || !object.name || !object.bucket) return;

    const file = getStorage().bucket(object.bucket).file(object.name);
    const byteCount = Number(object.size ?? 0);
    if (object.contentType !== "image/jpeg" || byteCount <= 0 || byteCount > 5 * 1024 * 1024) {
      await file.delete({ ignoreNotFound: true });
      return;
    }

    const [bytes] = await file.download();
    if (!isJPEG(bytes)) {
      await file.delete({ ignoreNotFound: true });
      return;
    }

    await writeAuditEvent({
      eventId: event.id,
      uid: target.uid,
      entityType: target.entityType,
      entityId: target.entityId,
      action: "UPDATE",
      eventTime: event.time
    });
  }
);

export const auditImageDeletion = onObjectDeleted(
  { region: functionRegion, retry: true },
  async (event) => {
    const name = event.data.name;
    if (!name) return;
    const target = storageObjectOwnerAndEntity(name);
    if (!target) return;

    await writeAuditEvent({
      eventId: event.id,
      uid: target.uid,
      entityType: target.entityType,
      entityId: target.entityId,
      action: "DELETE",
      eventTime: event.time
    });
  }
);

export const deleteMyAccount = onCall(
  { region: functionRegion, timeoutSeconds: 540, memory: "1GiB" },
  async (request) => {
    const uid = request.auth?.uid;
    if (!uid) throw new HttpsError("unauthenticated", "Sign in to delete this account.");

    const authTime = Number(request.auth?.token.auth_time);
    const nowSeconds = Math.floor(Date.now() / 1000);
    if (!Number.isFinite(authTime)
      || nowSeconds - authTime > recentAuthenticationWindowSeconds
      || authTime > nowSeconds + 30) {
      throw new HttpsError("failed-precondition", "Reauthenticate before deleting this account.");
    }

    const markerRef = firestore.collection("accountDeletionMarkers").doc(uid);
    const expiresAt = Timestamp.fromMillis(Date.now() + deletionMarkerRetentionDays * 24 * 60 * 60 * 1000);

    try {
      // Retain a short-lived marker so delayed Firestore/Storage triggers do not
      // recreate audit events after the account's records have been erased.
      await markerRef.set({
        status: "in_progress",
        startedAt: FieldValue.serverTimestamp(),
        expiresAt,
        schemaVersion: 1
      }, { merge: true });

      const userRef = firestore.collection("users").doc(uid);
      await firestore.recursiveDelete(userRef);

      const recipes = firestore.collection("recipes");
      while (true) {
        const page = await recipes.where("userId", "==", uid)
          .orderBy(FieldPath.documentId()).limit(200).get();
        if (page.empty) break;
        for (const recipeDocument of page.docs) {
          await firestore.recursiveDelete(recipeDocument.ref);
        }
      }

      const bucket = getStorage().bucket();
      await bucket.deleteFiles({ prefix: `users/${uid}/` });
      await bucket.deleteFiles({ prefix: `user_recipes/${uid}/` });
      await getAuth().deleteUser(uid);

      return { deleted: true };
    } catch (error) {
      try {
        await markerRef.set({
          status: "failed",
          failedAt: FieldValue.serverTimestamp(),
          expiresAt: Timestamp.fromMillis(Date.now() + deletionMarkerRetentionDays * 24 * 60 * 60 * 1000)
        }, { merge: true });
      } catch (markerError) {
        logger.error("Account deletion failure marker could not be updated.", {
          operation: "deleteMyAccount.markerFailure",
          code: (markerError as { code?: unknown }).code ?? "unknown"
        });
      }
      // Do not include UID, profile values, or recipe data in logs.
      logger.error("Account deletion did not complete; retry the authenticated request.", {
        operation: "deleteMyAccount",
        code: (error as { code?: unknown }).code ?? "unknown"
      });
      throw new HttpsError("internal", "Account data could not be fully removed. Retry or contact support.");
    }
  }
);

// Health consent is managed on the server. The account, recipes, shopping
// lists and settings are deliberately outside the cleanup scope.
const healthFields = [
  "dateOfBirth", "weight", "referenceWeightKg", "height", "gender",
  "activityLevel", "selectedDiets", "weightGoal", "canUseGeneralEstimates",
  "ageEligibilityConfirmedAt", "healthDataConsentAt", "profileWriteRevision"
] as const;

export const setHealthConsent = onCall(
  { region: functionRegion, timeoutSeconds: 540, enforceAppCheck: true },
  async (request) => {
    const uid = request.auth?.uid;
    if (!uid) throw new HttpsError("unauthenticated", "Sign in to manage consent.");
    const grant = request.data?.grant;
    const policyVersion = request.data?.policyVersion;
    if (typeof grant !== "boolean" ||
      (grant && (request.data?.explicitConsent !== true ||
        request.data?.minimumAgeConfirmed !== true ||
        policyVersion !== "2026-10-21"))) {
      throw new HttpsError("invalid-argument", "Explicit consent and the current policy are required.");
    }

    const profile = firestore.collection("users").doc(uid);
    // Store only the consent transition and policy version in the existing
    // retention-controlled audit collection. The write shares the state transaction.
    const auditTransition = (revision: number, state: "processing_stopped" | "granted") => {
      const eventId = `healthConsent-${revision}-${state}`;
      const retentionDays = Math.min(730, Math.max(30, auditRetentionDays.value()));
      return {
        ref: profile.collection("auditEvents").doc(eventId),
        data: {
          eventId, ownerUid: uid, entityType: "healthConsent", entityId: String(revision),
          action: "UPDATE", consentState: state, requestedAction: grant ? "grant" : "withdraw",
          policyVersion: "2026-10-21",
          eventAt: FieldValue.serverTimestamp(),
          expiresAt: Timestamp.fromMillis(Date.now() + retentionDays * 24 * 60 * 60 * 1000),
          schemaVersion: 1
        }
      };
    };
    // Mark processing as stopped before removing records. Every client health
    // write is denied while this marker is present.
    const revision = await firestore.runTransaction(async (transaction) => {
      const snapshot = await transaction.get(profile);
      if (!snapshot.exists) throw new HttpsError("failed-precondition", "Profile not found.");
      const data = snapshot.data()!;
      if (grant && data.healthDataConsentAt && data.ageEligibilityConfirmedAt && !data.healthConsentWithdrawnAt &&
          !data.healthCleanupPending && data.privacyPolicyVersion === policyVersion) {
        return null;
      }
      const next = (Number.isSafeInteger(data.healthConsentRevision) ? data.healthConsentRevision : 0) + 1;
      const changes: Record<string, unknown> = {
        healthConsentRevision: next,
        healthConsentWithdrawnAt: FieldValue.serverTimestamp(),
        healthCleanupPending: true,
        updatedAt: FieldValue.serverTimestamp()
      };
      if (!data.accountAgeConfirmedAt && data.ageEligibilityConfirmedAt) {
        changes.accountAgeConfirmedAt = data.ageEligibilityConfirmedAt;
      }
      for (const field of healthFields) changes[field] = FieldValue.delete();
      transaction.update(profile, changes);
      const audit = auditTransition(next, "processing_stopped");
      transaction.set(audit.ref, audit.data);
      return next;
    });

    if (revision === null) return { confirmed: true };
    try {
      const records = profile.collection("waterRecords");
      // Check the revision in every transaction. A delayed cleanup must never
      // delete records created after a later consent grant.
      while (true) {
        const finished = await firestore.runTransaction(async (transaction) => {
          const snapshot = await transaction.get(profile);
          if (!snapshot.exists || snapshot.data()?.healthConsentRevision !== revision ||
              snapshot.data()?.healthCleanupPending !== true) {
            throw new HttpsError("aborted", "Consent changed during cleanup. Please retry.");
          }
          const page = await transaction.get(records.limit(200));
          if (!page.empty) {
            for (const record of page.docs) transaction.delete(record.ref);
            return false;
          }
          const changes: Record<string, unknown> = {
            healthCleanupPending: false,
            updatedAt: FieldValue.serverTimestamp()
          };
          if (grant) {
            changes.healthConsentWithdrawnAt = FieldValue.delete();
            changes.healthDataConsentAt = FieldValue.serverTimestamp();
            changes.ageEligibilityConfirmedAt = FieldValue.serverTimestamp();
            changes.privacyPolicyVersion = policyVersion;
            const audit = auditTransition(revision, "granted");
            transaction.set(audit.ref, audit.data);
          }
          transaction.update(profile, changes);
          return true;
        });
        if (finished) break;
      }
      return { confirmed: true };
    } catch (error) {
      logger.error("Health data cleanup did not complete.", {
        operation: "setHealthConsent",
        code: (error as { code?: unknown }).code ?? "unknown"
      });
      throw new HttpsError("internal", "Health data cleanup is incomplete. Retry consent management.");
    }
  }
);
