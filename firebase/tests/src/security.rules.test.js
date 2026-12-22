import assert from 'node:assert/strict';
import fs from 'node:fs';
import { before, beforeEach, after, describe, it } from 'mocha';
import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment
} from '@firebase/rules-unit-testing';
import {
  collection,
  deleteDoc,
  doc,
  getDoc,
  getDocs,
  query,
  serverTimestamp,
  setDoc,
  updateDoc,
  where
} from 'firebase/firestore';
import {
  deleteObject,
  getBytes,
  ref,
  uploadBytes
} from 'firebase/storage';

const projectId = 'demo-recipeplannerios';
let testEnv;

const profile = (uid) => ({
  uid,
  firstName: 'Test',
  lastName: 'User',
  dateOfBirth: new Date('1990-01-01T00:00:00Z'),
  weight: 70,
  height: 170,
  gender: 'other',
  activityLevel: 'inactive',
  selectedDiets: [],
  healthDataConsentAt: new Date(),
  ageEligibilityConfirmedAt: new Date(),
  privacyPolicyVersion: '2026-10-21',
  createdAt: serverTimestamp(),
  updatedAt: serverTimestamp()
});

const recipe = (uid) => ({
  userId: uid,
  name: 'Test soup',
  category: 'SOUP, STEW & CURRY',
  preparationTimeMinutes: 30,
  servings: 2,
  ingredients: [{ name: 'Water', quantity: 1, unit: 'cup' }],
  instructions: ['Boil water.'],
  dateAdded: serverTimestamp(),
  createdAt: serverTimestamp(),
  updatedAt: serverTimestamp(),
  isFavorite: false
});

const mealPlan = (uid) => ({
  userId: uid,
  date: new Date('2026-10-31T00:00:00Z'),
  mealType: 'lunch',
  recipeId: 'recipe-a',
  recipeName: 'Soup',
  plannedServings: 2,
  createdAt: serverTimestamp(),
  updatedAt: serverTimestamp()
});

describe('Firebase ownership and data validation rules', function () {
  before(async function () {
    testEnv = await initializeTestEnvironment({
      projectId,
      firestore: { rules: fs.readFileSync(new URL('../../../firestore.rules', import.meta.url), 'utf8') },
      storage: { rules: fs.readFileSync(new URL('../../../storage.rules', import.meta.url), 'utf8') }
    });
  });

  beforeEach(async function () {
    await testEnv.clearFirestore();
    await testEnv.clearStorage();
  });

  after(async function () {
    await testEnv.cleanup();
  });

  it('denies all private Firestore and Storage access without authentication', async function () {
    const db = testEnv.unauthenticatedContext().firestore();
    const storage = testEnv.unauthenticatedContext().storage();
    await assertFails(getDoc(doc(db, 'users/user-a')));
    await assertFails(setDoc(doc(db, 'users/user-a/waterRecords/2026-10-31'), {
      userId: 'user-a', entries: [], amountMl: 0, timestamp: new Date()
    }));
    await assertFails(getDoc(doc(db, 'recipes/recipe-a')));
    await assertFails(uploadBytes(ref(storage, 'users/user-a/profile.jpg'), new Uint8Array([255, 216, 255]), {
      contentType: 'image/jpeg'
    }));
  });

  it('allows basic accounts and a one-time owner age confirmation without health consent', async function () {
    const db = testEnv.authenticatedContext('user-a').firestore();
    const ref = doc(db, 'users/user-a');
    await assertSucceeds(setDoc(ref, {
      uid: 'user-a', firstName: 'Test', lastName: 'User',
      createdAt: serverTimestamp(), updatedAt: serverTimestamp()
    }));
    await assertSucceeds(updateDoc(ref, {
      accountAgeConfirmedAt: serverTimestamp(), updatedAt: serverTimestamp()
    }));
    await assertFails(updateDoc(ref, {
      accountAgeConfirmedAt: new Date(), updatedAt: serverTimestamp()
    }));
    await assertFails(updateDoc(ref, {
      weight: 70, updatedAt: serverTimestamp()
    }));
  });

  it('prevents clients restoring consent or writing hydration after withdrawal', async function () {
    const owner = testEnv.authenticatedContext('user-a').firestore();
    const other = testEnv.authenticatedContext('user-b').firestore();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), 'users/user-a'), {
        uid: 'user-a', firstName: 'Test', lastName: 'User',
        healthConsentRevision: 1, healthConsentWithdrawnAt: new Date(),
        healthCleanupPending: false, privacyPolicyVersion: '2026-10-21',
        createdAt: new Date(), updatedAt: new Date()
      });
    });
    const ref = doc(owner, 'users/user-a');
    await assertSucceeds(updateDoc(ref, { firstName: 'Updated', updatedAt: serverTimestamp() }));
    await assertFails(updateDoc(ref, {
      healthDataConsentAt: new Date(), ageEligibilityConfirmedAt: new Date(),
      updatedAt: serverTimestamp()
    }));
    await assertFails(updateDoc(ref, {
      weight: 70, profileWriteRevision: 0, updatedAt: serverTimestamp()
    }));
    await assertFails(setDoc(doc(owner, 'users/user-a/waterRecords/day'), {
      userId: 'user-a', entries: [], amountMl: 0, timestamp: new Date()
    }));
    await assertFails(getDoc(doc(owner, 'users/user-a/waterRecords/day')));
    await assertFails(updateDoc(doc(other, 'users/user-a'), {
      firstName: 'Intruder', updatedAt: serverTimestamp()
    }));
  });

  it('allows basic edits after consent is granted before health details are entered', async function () {
    const owner = testEnv.authenticatedContext('user-a').firestore();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), 'users/user-a'), {
        uid: 'user-a', firstName: 'Test', lastName: 'User',
        healthConsentRevision: 1, healthCleanupPending: false,
        healthDataConsentAt: new Date(), ageEligibilityConfirmedAt: new Date(),
        privacyPolicyVersion: '2026-10-21', accountAgeConfirmedAt: new Date(),
        createdAt: new Date(), updatedAt: new Date()
      });
    });
    const ref = doc(owner, 'users/user-a');
    await assertSucceeds(updateDoc(ref, { firstName: 'Updated', updatedAt: serverTimestamp() }));
    await assertFails(updateDoc(ref, { healthDataConsentAt: new Date(), updatedAt: serverTimestamp() }));
  });

  it('allows positive hydration amounts only with active consent and within bounds', async function () {
    const owner = testEnv.authenticatedContext('user-a').firestore();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), 'users/user-a'), {
        ...profile('user-a'), healthConsentRevision: 1, healthCleanupPending: false
      });
    });
    const ref = doc(owner, 'users/user-a/waterRecords/2026-12-22');
    const record = { userId: 'user-a', entries: [], amountMl: 250, timestamp: new Date() };
    await assertSucceeds(setDoc(ref, record));
    await assertFails(setDoc(ref, { ...record, amountMl: 20001 }));
    await assertFails(setDoc(ref, { ...record, amountMl: -1 }));
  });

  it('requires the current consent revision for health profile edits', async function () {
    const owner = testEnv.authenticatedContext('user-a').firestore();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), 'users/user-a'), {
        ...profile('user-a'), healthConsentRevision: 2, healthCleanupPending: false,
        healthDataConsentAt: new Date(), ageEligibilityConfirmedAt: new Date(),
        privacyPolicyVersion: '2026-10-21'
      });
    });
    const ref = doc(owner, 'users/user-a');
    await assertFails(updateDoc(ref, { weight: 75, profileWriteRevision: 1, updatedAt: serverTimestamp() }));
    await assertSucceeds(updateDoc(ref, { weight: 75, profileWriteRevision: 2, updatedAt: serverTimestamp() }));
    await assertFails(updateDoc(ref, { healthConsentRevision: 3, updatedAt: serverTimestamp() }));
  });

  it('allows profile owners and rejects UID changes and unexpected fields', async function () {
    const db = testEnv.authenticatedContext('user-a').firestore();
    await assertSucceeds(setDoc(doc(db, 'users/user-a'), profile('user-a')));
    await assertSucceeds(getDoc(doc(db, 'users/user-a')));
    await assertSucceeds(updateDoc(doc(db, 'users/user-a'), {
      firstName: 'Updated', updatedAt: serverTimestamp()
    }));
    await assertFails(updateDoc(doc(db, 'users/user-a'), {
      uid: 'user-b', updatedAt: serverTimestamp()
    }));
    await assertFails(updateDoc(doc(db, 'users/user-a'), {
      isAdmin: true, updatedAt: serverTimestamp()
    }));
    await assertFails(setDoc(doc(db, 'users/user-b'), profile('user-a')));
  });

  it('isolates profiles, meal plans, hydration, shopping lists, and audit history between users', async function () {
    await testEnv.withSecurityRulesDisabled(async (context) => {
      const db = context.firestore();
      await setDoc(doc(db, 'users/user-a'), profile('user-a'));
      await setDoc(doc(db, 'users/user-a/mealPlan/meal-a'), {
        userId: 'user-a', date: new Date(), mealType: 'lunch', recipeId: 'r1',
        recipeName: 'Soup', plannedServings: 1, createdAt: new Date(), updatedAt: new Date()
      });
      await setDoc(doc(db, 'users/user-a/waterRecords/2026-10-31'), {
        userId: 'user-a', entries: [], amountMl: 0, timestamp: new Date()
      });
      await setDoc(doc(db, 'users/user-a/shoppingLists/current'), {
        userId: 'user-a', items: [], updatedAt: new Date()
      });
      await setDoc(doc(db, 'users/user-a/auditEvents/event-a'), {
        eventId: 'event-a', ownerUid: 'user-a', entityType: 'profile',
        entityId: 'user-a', action: 'UPDATE', eventAt: new Date(),
        expiresAt: new Date(Date.now() + 86400000), schemaVersion: 1
      });
    });

    const userA = testEnv.authenticatedContext('user-a').firestore();
    const userB = testEnv.authenticatedContext('user-b').firestore();
    await assertSucceeds(getDoc(doc(userA, 'users/user-a')));
    await assertFails(getDoc(doc(userB, 'users/user-a')));
    await assertFails(updateDoc(doc(userB, 'users/user-a'), {
      firstName: 'Intruder', updatedAt: serverTimestamp()
    }));
    await assertSucceeds(getDoc(doc(userA, 'users/user-a/mealPlan/meal-a')));
    await assertFails(getDoc(doc(userB, 'users/user-a/mealPlan/meal-a')));
    await assertFails(getDoc(doc(userB, 'users/user-a/waterRecords/2026-10-31')));
    await assertFails(getDoc(doc(userB, 'users/user-a/shoppingLists/current')));
    await assertFails(getDoc(doc(userB, 'users/user-a/auditEvents/event-a')));
    await assertFails(setDoc(doc(userB, 'users/user-a/mealPlan/forged'), mealPlan('user-a')));
  });

  it('supports owner recipe CRUD and rejects cross-owner, malformed, and public writes', async function () {
    const ownerDb = testEnv.authenticatedContext('user-a').firestore();
    const otherDb = testEnv.authenticatedContext('user-b').firestore();
    const ownerRecipe = doc(ownerDb, 'recipes/recipe-a');
    await assertSucceeds(setDoc(ownerRecipe, recipe('user-a')));
    await assertSucceeds(getDoc(ownerRecipe));
    await assertSucceeds(updateDoc(ownerRecipe, {
      name: 'Renamed soup', updatedAt: serverTimestamp()
    }));
    await assertFails(getDoc(doc(otherDb, 'recipes/recipe-a')));
    await assertFails(updateDoc(doc(otherDb, 'recipes/recipe-a'), {
      name: 'Stolen', updatedAt: serverTimestamp()
    }));
    await assertFails(deleteDoc(doc(otherDb, 'recipes/recipe-a')));
    await assertFails(setDoc(doc(ownerDb, 'recipes/forged'), recipe('user-b')));
    await assertFails(setDoc(doc(ownerDb, 'recipes/malformed'), {
      ...recipe('user-a'), isAdmin: true
    }));
    await assertFails(setDoc(doc(ownerDb, 'recipes/no-owner'), {
      ...recipe('user-a'), userId: 'public'
    }));
    await assertSucceeds(deleteDoc(ownerRecipe));
  });

  it('requires meal assignments to reference a recipe owned by the same account', async function () {
    const ownerDb = testEnv.authenticatedContext('user-a').firestore();
    const otherDb = testEnv.authenticatedContext('user-b').firestore();
    await assertSucceeds(setDoc(doc(ownerDb, 'recipes/owned-recipe'), recipe('user-a')));

    const validAssignment = {
      userId: 'user-a', date: new Date('2026-11-06T00:00:00Z'), mealType: 'dinner',
      recipeId: 'owned-recipe', recipeName: 'Test soup', plannedServings: 3,
      createdAt: serverTimestamp(), updatedAt: serverTimestamp()
    };
    await assertSucceeds(setDoc(doc(ownerDb, 'users/user-a/mealPlan/valid'), validAssignment));
    await assertSucceeds(setDoc(doc(ownerDb, 'users/user-a/mealPlan/repeat'), validAssignment));
    await assertFails(setDoc(doc(otherDb, 'users/user-b/mealPlan/foreign'), {
      ...validAssignment, userId: 'user-b'
    }));
    await assertFails(setDoc(doc(ownerDb, 'users/user-a/mealPlan/missing'), {
      ...validAssignment, recipeId: 'deleted-or-missing'
    }));
    await assertFails(setDoc(doc(ownerDb, 'users/user-a/mealPlan/path-like'), {
      ...validAssignment, recipeId: 'owned-recipe/nested'
    }));
    await assertSucceeds(deleteDoc(doc(ownerDb, 'users/user-a/mealPlan/valid')));
    await assertSucceeds(getDoc(doc(ownerDb, 'recipes/owned-recipe')));
  });

  it('allows typed owner-only settings and rejects unsupported preference values', async function () {
    const ownerDb = testEnv.authenticatedContext('user-a').firestore();
    const otherDb = testEnv.authenticatedContext('user-b').firestore();
    const settingsRef = doc(ownerDb, 'users/user-a/settings/preferences');
    await assertSucceeds(setDoc(settingsRef, {
      userId: 'user-a',
      preferences: {
        weightUnitPreference: 'kg',
        weekStartDay: 2,
        defaultMealType: 'dinner',
        highContrastMode: false,
        appLanguagePreference: 'pl'
      },
      updatedAt: serverTimestamp()
    }));
    await assertSucceeds(updateDoc(settingsRef, {
      'preferences.weekStartDay': 1,
      updatedAt: serverTimestamp()
    }));
    await assertFails(updateDoc(settingsRef, {
      'preferences.weekStartDay': 9,
      updatedAt: serverTimestamp()
    }));
    await assertFails(updateDoc(settingsRef, {
      'preferences.isAdmin': true,
      updatedAt: serverTimestamp()
    }));
    await assertFails(getDoc(doc(otherDb, 'users/user-a/settings/preferences')));
    await assertFails(setDoc(doc(ownerDb, 'users/user-a/settings/invalid'), {
      userId: 'user-a', preferences: { hapticsEnabled: 'yes' }, updatedAt: serverTimestamp()
    }));
  });

  it('allows a user to read only recipes guaranteed to belong to that user', async function () {
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), 'recipes/a'), { ...recipe('user-a'), dateAdded: new Date() });
      await setDoc(doc(context.firestore(), 'recipes/b'), { ...recipe('user-b'), dateAdded: new Date() });
    });
    const userA = testEnv.authenticatedContext('user-a').firestore();
    await assertSucceeds(getDocs(query(collection(userA, 'recipes'), where('userId', '==', 'user-a'))));
    await assertFails(getDocs(collection(userA, 'recipes')));
  });

  it('allows own JPEG uploads and denies foreign paths, non-JPEG, oversized, and foreign deletion', async function () {
    const userA = testEnv.authenticatedContext('user-a').storage();
    const userB = testEnv.authenticatedContext('user-b').storage();
    const jpeg = new Uint8Array([255, 216, 255, 217]);
    const ownPath = ref(userA, 'users/user-a/profile.jpg');
    await assertSucceeds(uploadBytes(ownPath, jpeg, { contentType: 'image/jpeg' }));
    await assertSucceeds(getBytes(ownPath));
    await assertFails(uploadBytes(ref(userA, 'users/user-b/profile.jpg'), jpeg, { contentType: 'image/jpeg' }));
    await assertFails(uploadBytes(ref(userA, 'user_recipes/user-a/recipe-a.jpg'), jpeg, { contentType: 'image/png' }));
    await assertFails(uploadBytes(ref(userA, 'user_recipes/user-a/recipe-big.jpg'), new Uint8Array(5 * 1024 * 1024 + 1), {
      contentType: 'image/jpeg'
    }));
    await assertFails(deleteObject(ref(userB, 'users/user-a/profile.jpg')));
  });

  it('prevents clients from creating trusted audit events', async function () {
    const ownerDb = testEnv.authenticatedContext('user-a').firestore();
    const event = doc(ownerDb, 'users/user-a/auditEvents/forged');
    await assertFails(setDoc(event, {
      eventId: 'forged', ownerUid: 'user-a', entityType: 'profile',
      entityId: 'user-a', action: 'UPDATE', eventAt: new Date(), expiresAt: new Date(), schemaVersion: 1
    }));
  });
});
