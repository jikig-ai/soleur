// Only the uniquely owned disposable PostgreSQL fixture may run this test.
import assert from 'node:assert/strict';
import postgres from '../node_modules/postgres/src/index.js';
import { createFixtureSocket } from './holder-evidence-test-docker-socket.mjs';

// Test-local only: the database transport is supplied by the disposable
// fixture below. Identities and commitments are synthetic caller assertions.
const valid = value => value && typeof value === 'object' &&
  ['run', 'turn', 'subject', 'workspace', 'conversation'].every(k =>
    typeof value[k] === 'string' && /^[a-z0-9-]{1,80}-synthetic$/.test(value[k])) &&
  Number.isSafeInteger(value.generation) && value.generation >= 0 &&
  Number.isSafeInteger(value.membershipEpoch) && value.membershipEpoch > 0 &&
  Number.isSafeInteger(value.version) && value.version > 0 &&
  typeof value.commitment === 'string' && /^[a-f0-9]{64}$/.test(value.commitment);

async function installSyntheticClaims(db) {
  await db`CREATE TABLE public.synthetic_codex_claims (
    run_id text NOT NULL, turn_id text NOT NULL, subject_id text NOT NULL,
    workspace_id text NOT NULL, conversation_id text NOT NULL, generation bigint NOT NULL,
    membership_epoch bigint NOT NULL,
    commitment text NOT NULL, version integer NOT NULL,
    disposition text NOT NULL CHECK (disposition IN ('accepted', 'not_dispatched')),
    revision integer NOT NULL DEFAULT 1,
    PRIMARY KEY (run_id, turn_id)
  )`;
  await db`CREATE TABLE public.synthetic_codex_status_scope (
    conversation_id text PRIMARY KEY, workspace_id text NOT NULL, run_id text NOT NULL,
    owner_id text NOT NULL, generation bigint NOT NULL, membership_epoch bigint NOT NULL
  )`;
  await db`CREATE ROLE synthetic_codex_member NOLOGIN`;
  await db`CREATE FUNCTION public.synthetic_codex_turn_status(
    p_conversation_id text, p_generation bigint, p_turn_id text, p_commitment text, p_version integer
  ) RETURNS TABLE (outcome text, revision integer)
  LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
  AS $$
    SELECT c.disposition, c.revision
    FROM public.synthetic_codex_status_scope AS s
    JOIN public.synthetic_codex_claims AS c
      ON c.conversation_id = s.conversation_id AND c.workspace_id = s.workspace_id AND c.run_id = s.run_id
     AND c.subject_id = s.owner_id AND c.generation = s.generation AND c.membership_epoch = s.membership_epoch
    WHERE s.owner_id = NULLIF(current_setting('fixture.authenticated_subject', true), '')
      AND s.conversation_id = p_conversation_id AND s.generation = p_generation
      AND c.turn_id = p_turn_id AND c.commitment = p_commitment AND c.version = p_version
  $$`;
  await db`REVOKE ALL ON FUNCTION public.synthetic_codex_turn_status(text, bigint, text, text, integer) FROM PUBLIC`;
  await db`GRANT EXECUTE ON FUNCTION public.synthetic_codex_turn_status(text, bigint, text, text, integer)
    TO synthetic_codex_member`;
}

function lockCurrentSyntheticScope(db, value) {
  // If a binding change already holds the row, PostgreSQL rechecks these
  // predicates after the lock wait.
  return db`WITH current_scope AS MATERIALIZED (
    SELECT 1 FROM public.synthetic_codex_status_scope AS s
    WHERE s.conversation_id = ${value.conversation} AND s.workspace_id = ${value.workspace}
      AND s.run_id = ${value.run} AND s.owner_id = ${value.subject}
      AND s.generation = ${value.generation} AND s.membership_epoch = ${value.membershipEpoch}
    FOR SHARE OF s
  )`;
}

async function insertSyntheticDisposition(db, value, disposition) {
  const inserted = await db`${lockCurrentSyntheticScope(db, value)}
    INSERT INTO public.synthetic_codex_claims
    (run_id, turn_id, subject_id, workspace_id, conversation_id, generation, membership_epoch, commitment, version, disposition)
    SELECT ${value.run}, ${value.turn}, ${value.subject}, ${value.workspace}, ${value.conversation},
      ${value.generation}, ${value.membershipEpoch}, ${value.commitment}, ${value.version}, ${disposition}
    FROM current_scope
    ON CONFLICT (run_id, turn_id) DO NOTHING RETURNING run_id`;
  return inserted.length === 1;
}

async function claimSyntheticTurn(db, value) {
  if (!valid(value)) return 'unknown';
  if (await insertSyntheticDisposition(db, value, 'accepted')) return 'inserted_in_transaction';
  const [existing] = await db`${lockCurrentSyntheticScope(db, value)}
    SELECT 1 FROM public.synthetic_codex_claims
    WHERE ${matchesSyntheticTurn(db, value)} AND disposition = 'accepted'
      AND EXISTS (SELECT FROM current_scope)`;
  return existing ? 'existing_row' : 'unknown';
}

function matchesSyntheticTurn(db, value) {
  return db`run_id = ${value.run} AND turn_id = ${value.turn} AND subject_id = ${value.subject}
    AND workspace_id = ${value.workspace} AND conversation_id = ${value.conversation}
    AND generation = ${value.generation} AND membership_epoch = ${value.membershipEpoch}
    AND commitment = ${value.commitment} AND version = ${value.version}`;
}

async function readSyntheticDisposition(db, value) {
  if (!valid(value)) return { outcome: 'unknown' };
  const [row] = await db`SELECT disposition AS outcome, revision FROM public.synthetic_codex_claims
    WHERE ${matchesSyntheticTurn(db, value)}`;
  return row ?? { outcome: 'unknown' };
}

async function readSyntheticTurn(db, value) {
  const { outcome } = await readSyntheticDisposition(db, value);
  return outcome === 'accepted' ? 'accepted' : 'unknown';
}

// Only the synthetic pre-admission authority records a definitive refusal.
// An unresolved or absent claim never grants retry authority.
async function recordSyntheticNonDispatch(db, value) {
  if (!valid(value)) return 'unknown';
  return await insertSyntheticDisposition(db, value, 'not_dispatched') ? 'not_dispatched' : 'unknown';
}

async function retrySyntheticTurn(db, value, revision) {
  if (!valid(value) || !Number.isInteger(revision) || revision < 1 || revision >= 2 ** 31) return 'unknown';
  const rows = await db`${lockCurrentSyntheticScope(db, value)}
    UPDATE public.synthetic_codex_claims
    SET disposition = 'accepted', revision = revision + 1
    WHERE ${matchesSyntheticTurn(db, value)} AND disposition = 'not_dispatched' AND revision = ${revision}
      AND EXISTS (SELECT FROM current_scope)
    RETURNING revision`;
  return rows.length === 1 ? 'accepted' : 'unknown';
}

async function waitForSyntheticLock(observer, pid) {
  const deadline = Date.now() + 5000;
  while (Date.now() < deadline) {
    const rows = await observer`SELECT wait_event_type FROM pg_catalog.pg_stat_activity WHERE pid = ${pid}`;
    if (rows[0]?.wait_event_type === 'Lock') return true;
    await new Promise(resolve => setTimeout(resolve, 10));
  }
  return false;
}

assert.match(process.env.SYNTHETIC_DB ?? '', /^holder_evidence_test_[0-9]+$/);
assert.match(process.env.SYNTHETIC_PASSWORD ?? '', /^[a-f0-9]{48}$/);
const fixture = { id: process.env.SYNTHETIC_CONTAINER_ID, image: process.env.SYNTHETIC_CONTAINER_IMAGE,
  marker: process.env.SYNTHETIC_CONTAINER_MARKER, password: process.env.SYNTHETIC_PASSWORD };
const connect = () => postgres({ host: '127.0.0.1', port: 5432, socket: () => createFixtureSocket(fixture),
  database: process.env.SYNTHETIC_DB, username: 'postgres', password: process.env.SYNTHETIC_PASSWORD,
  max: 1, connect_timeout: 5 });
const turn = { run: 'run-synthetic', turn: 'turn-synthetic', subject: 'subject-synthetic',
  workspace: 'workspace-synthetic', conversation: 'conversation-synthetic', generation: 1,
  commitment: 'a'.repeat(64), version: 1, membershipEpoch: 1 };
const discarded = { ...turn, turn: 'discarded-response-synthetic' };
const nonDispatch = { ...turn, turn: 'status-non-dispatch-synthetic' };

async function rehearseClaimWrites() {
  const first = connect(), second = connect(), restarted = connect();
  try {
    await installSyntheticClaims(first);
    await first`INSERT INTO public.synthetic_codex_status_scope
      (conversation_id, workspace_id, run_id, owner_id, generation, membership_epoch)
      VALUES (${turn.conversation}, ${turn.workspace}, ${turn.run}, ${turn.subject}, ${turn.generation}, ${turn.membershipEpoch})`;
    assert.equal(await readSyntheticTurn(first, turn), 'unknown');
    const pair = await Promise.all([claimSyntheticTurn(first, turn), claimSyntheticTurn(second, turn)]);
    assert.deepEqual(pair.sort(), ['existing_row', 'inserted_in_transaction']);
    assert.equal(await readSyntheticTurn(second, turn), 'accepted');
    for (const field of ['subject', 'workspace', 'conversation', 'commitment', 'generation', 'version', 'membershipEpoch']) {
      const replacement = typeof turn[field] === 'number' ? 2 : field === 'commitment' ? 'b'.repeat(64) : `other-${turn[field]}`;
      const changed = { ...turn, [field]: replacement };
      assert.equal(await claimSyntheticTurn(first, changed), 'unknown');
      assert.equal(await readSyntheticTurn(second, changed), 'unknown');
    }
    const competing = { ...turn, turn: 'competing-synthetic' };
    const collision = await Promise.all([claimSyntheticTurn(first, competing),
      claimSyntheticTurn(second, { ...competing, commitment: 'b'.repeat(64) })]);
    assert.deepEqual(collision.sort(), ['inserted_in_transaction', 'unknown']);
    const delayed = { ...turn, turn: 'delayed-synthetic' };
    let notifyInserted, release;
    const inserted = new Promise(resolve => { notifyInserted = resolve; });
    const hold = new Promise(resolve => { release = resolve; });
    const transaction = first.begin(async tx => {
      assert.equal(await claimSyntheticTurn(tx, delayed), 'inserted_in_transaction');
      notifyInserted();
      await hold;
    });
    try {
      await inserted;
      assert.equal(await readSyntheticTurn(second, delayed), 'unknown');
      const [{ pid }] = await second`SELECT pg_backend_pid() AS pid`;
      const competingClaim = claimSyntheticTurn(second, delayed);
      assert.equal(await waitForSyntheticLock(restarted, pid), true, 'competing insert did not reach a database lock wait');
      release();
      await transaction;
      assert.equal(await competingClaim, 'existing_row');
    } finally { release(); }
    const rolledBack = { ...turn, turn: 'rolled-back-synthetic' };
    let rollbackInserted, releaseRollback;
    const rollbackReady = new Promise(resolve => { rollbackInserted = resolve; });
    const rollbackGate = new Promise(resolve => { releaseRollback = resolve; });
    const rollback = first.begin(async tx => {
      assert.equal(await claimSyntheticTurn(tx, rolledBack), 'inserted_in_transaction');
      rollbackInserted();
      await rollbackGate;
      throw new Error('synthetic rollback');
    });
    const rollbackResult = assert.rejects(rollback, /synthetic rollback/);
    try {
      await rollbackReady;
      assert.equal(await readSyntheticTurn(second, rolledBack), 'unknown');
      const [{ pid }] = await second`SELECT pg_backend_pid() AS pid`;
      const waiter = claimSyntheticTurn(second, rolledBack);
      assert.equal(await waitForSyntheticLock(restarted, pid), true, 'rollback competitor did not reach a database lock wait');
      releaseRollback();
      await rollbackResult;
      assert.equal(await waiter, 'inserted_in_transaction');
      assert.equal(await readSyntheticTurn(restarted, rolledBack), 'accepted');
    } finally { releaseRollback(); }
    const laterRead = { ...turn, turn: 'later-read-synthetic' };
    assert.equal(await claimSyntheticTurn(first, laterRead), 'inserted_in_transaction');
    await first.end({ timeout: 2 });
    assert.equal(await readSyntheticTurn(second, laterRead), 'accepted');
    assert.equal(await readSyntheticTurn(restarted, laterRead), 'accepted');
    assert.equal(await claimSyntheticTurn(restarted, laterRead), 'existing_row');
    const transient = connect();
    try {
      await assert.rejects((async () => {
        await claimSyntheticTurn(transient, discarded);
        throw new Error('synthetic discarded response');
      })(), /synthetic discarded response/);
    } finally { await transient.end({ timeout: 2 }); }
    const fresh = connect();
    try {
      assert.equal(await readSyntheticTurn(fresh, discarded), 'accepted');
      assert.equal(await claimSyntheticTurn(fresh, discarded), 'existing_row');
    } finally { await fresh.end({ timeout: 2 }); }
    const refused = { ...turn, turn: 'refused-synthetic' };
    assert.equal(await retrySyntheticTurn(second, refused, 1), 'unknown');
    assert.equal(await recordSyntheticNonDispatch(second, refused), 'not_dispatched');
    assert.deepEqual(await readSyntheticDisposition(restarted, refused), {
      outcome: 'not_dispatched', revision: 1,
    });
    assert.equal(await claimSyntheticTurn(restarted, refused), 'unknown');
    for (const field of ['subject', 'workspace', 'conversation', 'commitment', 'generation', 'version', 'membershipEpoch']) {
      const replacement = typeof turn[field] === 'number' ? 2 : field === 'commitment' ? 'b'.repeat(64) : `other-${turn[field]}`;
      const changed = { ...refused, [field]: replacement };
      assert.equal(await retrySyntheticTurn(second, changed, 1), 'unknown');
      assert.deepEqual(await readSyntheticDisposition(second, changed), { outcome: 'unknown' });
    }
    assert.equal(await retrySyntheticTurn(second, refused, 2), 'unknown');
    const retries = await Promise.all([
      retrySyntheticTurn(second, refused, 1),
      retrySyntheticTurn(restarted, refused, 1),
    ]);
    assert.deepEqual(retries.sort(), ['accepted', 'unknown']);
    assert.equal(await retrySyntheticTurn(restarted, refused, 1), 'unknown');
    assert.equal(await recordSyntheticNonDispatch(second, refused), 'unknown');
    const afterRetry = connect();
    try {
      assert.deepEqual(await readSyntheticDisposition(afterRetry, refused), {
        outcome: 'accepted', revision: 2,
      });
    } finally { await afterRetry.end({ timeout: 2 }); }

    assert.equal(await recordSyntheticNonDispatch(second, nonDispatch), 'not_dispatched');
    await restarted`UPDATE public.synthetic_codex_status_scope SET membership_epoch = 2
      WHERE conversation_id = ${turn.conversation}`;
    const staleTurn = { ...turn, turn: 'stale-binding-synthetic' };
    assert.equal(await claimSyntheticTurn(second, staleTurn), 'unknown',
      'a superseded binding cannot authorize a new claim');
    assert.equal(await recordSyntheticNonDispatch(second, staleTurn), 'unknown',
      'a superseded binding cannot record a new refusal');
    assert.deepEqual(await readSyntheticDisposition(second, staleTurn), { outcome: 'unknown' });
    assert.equal(await claimSyntheticTurn(second, discarded), 'unknown',
      'a superseded binding cannot replay acceptance through claim admission');
    assert.equal(await retrySyntheticTurn(second, nonDispatch, 1), 'unknown',
      'a matching refusal cannot authorize retry after membership recreation');
    assert.deepEqual(await readSyntheticDisposition(second, nonDispatch), {
      outcome: 'not_dispatched', revision: 1,
    });
    await restarted`UPDATE public.synthetic_codex_status_scope SET membership_epoch = ${turn.membershipEpoch}
      WHERE conversation_id = ${turn.conversation}`;

    const observer = connect();
    let retryAfterScopeChange;
    try {
      const [{ pid }] = await second`SELECT pg_backend_pid() AS pid`;
      await restarted.begin(async tx => {
        await tx`UPDATE public.synthetic_codex_status_scope SET membership_epoch = 2
          WHERE conversation_id = ${turn.conversation}`;
        retryAfterScopeChange = retrySyntheticTurn(second, nonDispatch, 1);
        assert.equal(await waitForSyntheticLock(observer, pid), true,
          'retry did not wait for the in-flight membership change');
      });
      assert.equal(await retryAfterScopeChange, 'unknown');
      assert.deepEqual(await readSyntheticDisposition(second, nonDispatch), {
        outcome: 'not_dispatched', revision: 1,
      });
    } finally { await observer.end({ timeout: 2 }); }
    await restarted`UPDATE public.synthetic_codex_status_scope SET membership_epoch = ${turn.membershipEpoch}
      WHERE conversation_id = ${turn.conversation}`;
    console.log('synthetic claim prototype passed');
  } finally {
    await first.end({ timeout: 2 });
    await second.end({ timeout: 2 });
    await restarted.end({ timeout: 2 });
  }
}

async function rehearseStatusAfterRestart() {
  // The fixture injects a verified subject the way an authenticated gateway
  // would. The status function receives no subject, workspace, run or epoch
  // argument from its caller.
  const control = connect();
  const statusClient = connect();
  const status = (query = discarded, subject = turn.subject) => statusClient.begin(async tx => {
    await tx`SET TRANSACTION READ ONLY`;
    await tx`SELECT set_config('fixture.authenticated_subject', ${subject}, true)`;
    await tx`SET LOCAL ROLE synthetic_codex_member`;
    const [row] = await tx`SELECT * FROM public.synthetic_codex_turn_status(
      ${query.conversation}, ${query.generation}, ${query.turn}, ${query.commitment}, ${query.version})`;
    return row ?? { outcome: 'unknown' };
  });
  try {
    assert.deepEqual(await status(), { outcome: 'accepted', revision: 1 });
    assert.deepEqual(await status(discarded, ''), { outcome: 'unknown' });
    assert.deepEqual(await status(discarded, 'different-subject-synthetic'), { outcome: 'unknown' });
    assert.deepEqual(await status({ ...discarded, conversation: 'other-conversation-synthetic' }), { outcome: 'unknown' });
    assert.deepEqual(await status({ ...discarded, generation: 2 }), { outcome: 'unknown' });
    assert.deepEqual(await status({ ...discarded, commitment: 'b'.repeat(64) }), { outcome: 'unknown' });
    assert.deepEqual(await status({ ...discarded, version: 2 }), { outcome: 'unknown' });
    assert.deepEqual(await status({ ...discarded, turn: 'missing-turn-synthetic' }), { outcome: 'unknown' });
    await assert.rejects(statusClient.begin(async tx => {
      await tx`SET LOCAL ROLE synthetic_codex_member`;
      await tx`SELECT * FROM public.synthetic_codex_claims`;
    }), { code: '42501' });

    assert.deepEqual(await status(nonDispatch), { outcome: 'not_dispatched', revision: 1 });
    assert.deepEqual(await status(nonDispatch), { outcome: 'not_dispatched', revision: 1 });
    await control`UPDATE public.synthetic_codex_status_scope SET workspace_id = 'other-workspace-synthetic'`;
    assert.deepEqual(await status(), { outcome: 'unknown' });
    await control`UPDATE public.synthetic_codex_status_scope SET workspace_id = ${turn.workspace}, run_id = 'other-run-synthetic'`;
    assert.deepEqual(await status(), { outcome: 'unknown' });
    await control`UPDATE public.synthetic_codex_status_scope SET run_id = ${turn.run}`;
    await control`UPDATE public.synthetic_codex_status_scope SET generation = 2`;
    assert.deepEqual(await status(), { outcome: 'unknown' });
    await control`UPDATE public.synthetic_codex_status_scope SET generation = 1, membership_epoch = 2`;
    assert.deepEqual(await status(), { outcome: 'unknown' });
    assert.deepEqual(await status(nonDispatch), { outcome: 'unknown' });
    await control`DELETE FROM public.synthetic_codex_status_scope`;
    assert.deepEqual(await status(), { outcome: 'unknown' });
    console.log('synthetic authenticated turn status verified after restart');
  } finally {
    await statusClient.end({ timeout: 2 });
    await control.end({ timeout: 2 });
  }
}

const phase = process.argv[2];
if (phase === 'verify-status-after-restart') await rehearseStatusAfterRestart();
else {
  assert.equal(phase, undefined, 'unexpected claim fixture phase');
  await rehearseClaimWrites();
}
