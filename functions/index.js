const functions = require('firebase-functions');
const admin = require('firebase-admin');
admin.initializeApp();

const VERIFIED_ADMIN_ALLOWLIST = [
  "nikkhilbarwar@gmail.com",
  "anitamishra1714@gmail.com",
  "missadvocate06@gmail.com"
];

exports.activateLicense = functions.https.onCall(async (data, context) => {
  // 1. Verify authentication (Obtain UID exclusively from server-verified request.auth.uid)
  if (!context.auth) {
    throw new functions.https.HttpsError(
      'unauthenticated',
      'The function must be called while authenticated.'
    );
  }

  const uid = context.auth.uid;
  const licenseKey = data.licenseKey ? data.licenseKey.trim() : null;

  if (!licenseKey) {
    throw new functions.https.HttpsError(
      'invalid-argument',
      'The function must be called with a valid licenseKey.'
    );
  }

  const db = admin.firestore();
  const licenseRef = db.collection('licenses').doc(licenseKey);

  try {
    return await db.runTransaction(async (transaction) => {
      const snapshot = await transaction.get(licenseRef);
      if (!snapshot.exists) {
        throw new functions.https.HttpsError(
          'not-found',
          'Invalid License Key.'
        );
      }

      const licenseData = snapshot.data();
      const existingOwner = licenseData.ownerId || licenseData.activatedBy;

      // Check if already registered to another user (Prevent reassignment)
      if (existingOwner && existingOwner !== uid) {
        throw new functions.https.HttpsError(
          'permission-denied',
          'Key already registered on another device/account.'
        );
      }

      // Check expiry if not lifetime
      if (licenseData.isLifetime !== true && licenseData.validTill) {
        let expiry;
        if (typeof licenseData.validTill.toDate === 'function') {
          expiry = licenseData.validTill.toDate();
        } else {
          expiry = new Date(licenseData.validTill);
        }
        if (!isNaN(expiry.getTime()) && expiry < new Date()) {
          throw new functions.https.HttpsError(
            'failed-precondition',
            'License Expired.'
          );
        }
      }

      // Update ownership using server-side timestamps and verified UID
      transaction.update(licenseRef, {
        'ownerId': uid,
        'activatedBy': uid,
        'activated': true,
        'activeDeviceId': data.deviceId || null,
        'activatedAt': admin.firestore.FieldValue.serverTimestamp(),
        'lastUsedAt': admin.firestore.FieldValue.serverTimestamp(),
      });

      return { success: true, message: 'License activated successfully.' };
    });
  } catch (error) {
    if (error instanceof functions.https.HttpsError) {
      throw error;
    }
    throw new functions.https.HttpsError('internal', error.message);
  }
});

exports.verifyOwnerAccess = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Authentication required.');
  }

  const uid = context.auth.uid;
  const licenseKey = data.licenseKey ? data.licenseKey.trim() : null;

  if (!licenseKey) {
    throw new functions.https.HttpsError('invalid-argument', 'License key required.');
  }

  const db = admin.firestore();
  const licenseRef = db.collection('licenses').doc(licenseKey);
  const snapshot = await licenseRef.get();

  if (!snapshot.exists) {
    throw new functions.https.HttpsError('not-found', 'License not found.');
  }

  const dataDoc = snapshot.data();

  // STRICT CANONICAL OWNER CHECK: ownerId MUST be set and equal context.auth.uid. Never fall back to activatedBy.
  const canonicalOwner = (typeof dataDoc.ownerId === 'string' && dataDoc.ownerId.trim().length > 0)
    ? dataDoc.ownerId.trim()
    : null;

  if (!canonicalOwner || canonicalOwner !== uid) {
    throw new functions.https.HttpsError('permission-denied', 'User is not the canonical owner of this license.');
  }

  if (dataDoc.status !== 'active') {
    throw new functions.https.HttpsError('permission-denied', 'License is blocked or inactive.');
  }

  if (dataDoc.isLifetime !== true) {
    if (!dataDoc.validTill) {
      throw new functions.https.HttpsError('failed-precondition', 'License validTill date missing.');
    }

    let expiry;
    if (typeof dataDoc.validTill.toDate === 'function') {
      expiry = dataDoc.validTill.toDate();
    } else if (typeof dataDoc.validTill === 'string' || typeof dataDoc.validTill === 'number') {
      expiry = new Date(dataDoc.validTill);
    } else {
      throw new functions.https.HttpsError('failed-precondition', 'License validTill date format invalid.');
    }

    if (!expiry || isNaN(expiry.getTime()) || expiry < new Date()) {
      throw new functions.https.HttpsError('failed-precondition', 'License has expired or validTill date is invalid.');
    }
  }

  return { verified: true, licenseKey: licenseKey, ownerId: canonicalOwner };
});

exports.setAdminClaim = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Authentication required.');
  }

  // STRICT REQUIREMENT: Only an already-authorized Admin can assign new admin claims.
  if (context.auth.token.admin !== true) {
    throw new functions.https.HttpsError('permission-denied', 'Only existing administrators can provision new admin claims.');
  }

  const targetEmail = data.email ? data.email.toLowerCase().trim() : null;

  if (!targetEmail || !VERIFIED_ADMIN_ALLOWLIST.includes(targetEmail)) {
    throw new functions.https.HttpsError('permission-denied', 'Unauthorized admin assignment.');
  }

  try {
    const userRecord = await admin.auth().getUserByEmail(targetEmail);
    const existingClaims = userRecord.customClaims || {};
    await admin.auth().setCustomUserClaims(userRecord.uid, { ...existingClaims, admin: true });

    // Update admins/{uid} metadata
    const db = admin.firestore();
    await db.collection('admins').doc(userRecord.uid).set({
      'email': targetEmail,
      'role': 'super_admin',
      'status': 'active',
      'updatedAt': admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });

    return { success: true, message: `Admin claim set for ${targetEmail}` };
  } catch (error) {
    throw new functions.https.HttpsError('internal', error.message);
  }
});

exports.revokeAdminClaim = functions.https.onCall(async (data, context) => {
  if (!context.auth || context.auth.token.admin !== true) {
    throw new functions.https.HttpsError('permission-denied', 'Only existing administrators can revoke admin claims.');
  }

  const targetEmail = data.email ? data.email.toLowerCase().trim() : null;
  if (!targetEmail || !VERIFIED_ADMIN_ALLOWLIST.includes(targetEmail)) {
    throw new functions.https.HttpsError('permission-denied', 'Invalid or unauthorized admin email.');
  }

  try {
    const userRecord = await admin.auth().getUserByEmail(targetEmail);
    const existingClaims = userRecord.customClaims || {};
    delete existingClaims.admin;
    await admin.auth().setCustomUserClaims(userRecord.uid, existingClaims);

    const db = admin.firestore();
    await db.collection('admins').doc(userRecord.uid).set({
      'status': 'revoked',
      'updatedAt': admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });

    return { success: true, message: `Admin claim revoked for ${targetEmail}` };
  } catch (error) {
    throw new functions.https.HttpsError('internal', error.message);
  }
});
