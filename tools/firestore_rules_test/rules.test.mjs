import { after, before, beforeEach, test } from 'node:test';
import { readFileSync } from 'node:fs';
import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import {
  arrayUnion, collection, deleteDoc, doc, getDoc, getDocs, query, setDoc,
  where,
} from 'firebase/firestore';

let env;
const as = (uid) => env.authenticatedContext(uid).firestore();
const anon = () => env.unauthenticatedContext().firestore();
const mine = (db, uid) =>
  query(collection(db, 'children'), where('caregiverIds', 'array-contains', uid));
// The exact shape FirestoreChildRepository.saveChild writes.
const save = (db, uid, id = 'c1', name = 'Sample') =>
  setDoc(doc(db, `children/${id}`),
    { name, supportLevel: 'Beginner', caregiverIds: arrayUnion(uid) },
    { merge: true });

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-autimate',
    firestore: {
      rules: readFileSync(new URL('../../firestore.rules', import.meta.url), 'utf8'),
    },
  });
});
beforeEach(() => env.clearFirestore());
after(() => env.cleanup());

test('a caregiver creates, edits, lists and reads their child', async () => {
  const db = as('parent');
  await assertSucceeds(save(db, 'parent'));
  await assertSucceeds(save(db, 'parent', 'c1', 'Renamed'));
  const list = await assertSucceeds(getDocs(mine(db, 'parent')));
  if (list.size !== 1) throw new Error(`expected 1 child, got ${list.size}`);
  await assertSucceeds(getDoc(doc(db, 'children/c1')));
});

test('a new caregiver can list and gets nothing', async () => {
  await assertSucceeds(getDocs(mine(as('new'), 'new')));
});

test('another family is refused everywhere', async () => {
  await save(as('parent'), 'parent');
  await setDoc(doc(as('parent'), 'children/c1/sessions/s1'), { childId: 'c1' });
  const db = as('stranger');
  await assertFails(getDoc(doc(db, 'children/c1')));
  await assertFails(getDocs(mine(db, 'parent')));
  await assertFails(getDocs(collection(db, 'children')));
  await assertFails(save(db, 'stranger'));
  await assertFails(getDocs(collection(db, 'children/c1/sessions')));
  await assertFails(setDoc(doc(db, 'children/c1/sessions/s2'), { childId: 'c1' }));
});

test('signed-out requests are refused', async () => {
  await save(as('parent'), 'parent');
  await assertFails(getDoc(doc(anon(), 'children/c1')));
  await assertFails(save(anon(), 'nobody', 'c2'));
});

test('a child cannot be created for somebody else', async () => {
  await assertFails(save(as('parent'), 'other'));
});

test('history can be added and replayed but not deleted or moved', async () => {
  const db = as('parent');
  await save(db, 'parent');
  for (const kind of ['sessions', 'cardUsage', 'observations']) {
    const ref = doc(db, `children/c1/${kind}/x`);
    const data = { childId: 'c1', authorRole: 'parent' };
    await assertSucceeds(setDoc(ref, data, { merge: true }));
    await assertSucceeds(setDoc(ref, data, { merge: true }));
    await assertSucceeds(getDocs(collection(db, `children/c1/${kind}`)));
    await assertFails(deleteDoc(ref));
  }
  await assertFails(setDoc(doc(db, 'children/c1/sessions/x'), { childId: 'c2' }));
});

test('history needs its child document to exist first', async () => {
  await assertFails(
    setDoc(doc(as('parent'), 'children/ghost/sessions/s'), { childId: 'ghost' }));
});

test('a shared therapist sees that child only', async () => {
  const db = as('parent');
  await save(db, 'parent', 'c1');
  await save(db, 'parent', 'c2');
  await assertSucceeds(setDoc(doc(db, 'children/c1'),
    { caregiverIds: arrayUnion('therapist') }, { merge: true }));
  await assertSucceeds(getDoc(doc(as('therapist'), 'children/c1')));
  await assertFails(getDoc(doc(as('therapist'), 'children/c2')));
});

test('unknown collections are closed', async () => {
  await assertFails(setDoc(doc(as('parent'), 'other/x'), { a: 1 }));
});
