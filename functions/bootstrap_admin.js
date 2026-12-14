// Trusted Out-of-Band Migration Script for Initial Admin Provisioning
// Run via: node functions/bootstrap_admin.js <email> using Firebase Admin SDK credentials
const admin = require('firebase-admin');
admin.initializeApp();

const VERIFIED_ADMIN_ALLOWLIST = [
  "nikkhilbarwar@gmail.com",
  "anitamishra1714@gmail.com",
  "missadvocate06@gmail.com"
];

async function bootstrapAdmin(email) {
  const normalizedEmail = email ? email.toLowerCase().trim() : null;

  if (!normalizedEmail || !VERIFIED_ADMIN_ALLOWLIST.includes(normalizedEmail)) {
    console.error(`❌ Security Violation: Email '${normalizedEmail}' is NOT in the verified admin allowlist.`);
    process.exit(1);
  }

  try {
    const projectId = admin.app().options.projectId;
    console.log(`🔒 Verifying Firebase Project ID: ${projectId}`);

    const userRecord = await admin.auth().getUserByEmail(normalizedEmail);
    const existingClaims = userRecord.customClaims || {};

    // Preserve unrelated custom claims while assigning admin: true
    await admin.auth().setCustomUserClaims(userRecord.uid, { ...existingClaims, admin: true });

    const db = admin.firestore();
    await db.collection('admins').doc(userRecord.uid).set({
      'email': normalizedEmail,
      'role': 'super_admin',
      'status': 'active',
      'updatedAt': admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });

    console.log(`✅ Successfully bootstrapped admin claim for ${normalizedEmail} (UID: ${userRecord.uid}) on project ${projectId}`);
    process.exit(0);
  } catch (error) {
    console.error(`❌ Error bootstrapping admin for ${normalizedEmail}:`, error);
    process.exit(1);
  }
}

const targetEmail = process.argv[2] || "nikkhilbarwar@gmail.com";
bootstrapAdmin(targetEmail);
