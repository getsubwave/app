// Tune-ins and tune-outs from Siri, Shortcuts, Spotlight and the Control
// (src/intents/tune-flow.ts), and Android Auto's picks, which tune in the same
// way (src/intents/car-picks.ts): with the player mounted every load is handed to
// it, so it goes through StreamRecovery; only with none mounted does the
// intent load the stream itself. Also the mounted player's side of a station
// switch (src/lib/remote-play.ts) and the bridge's deadline
// (src/intents/deadline.ts).

import assert from 'node:assert/strict';
import test, { type TestContext } from 'node:test';
import {
  FALLBACK_BUDGET_MS,
  intentDeadline,
  REPLY_MARGIN_MS,
  timeLeft,
  TIMED_OUT,
  within,
} from '../src/intents/deadline.ts';
import { NO_STATION_MESSAGE } from '../src/intents/station-messages.ts';
import { CAR_PICK_BUDGET_MS, createCarPicks } from '../src/intents/car-picks.ts';
import {
  ARRIVAL_WAIT_MS,
  NOT_SAVED_MESSAGE,
  tuneIn,
  tuneInByName,
  tuneOut,
  type TuneDeps,
} from '../src/intents/tune-flow.ts';
import {
  claimRemotePlay,
  playerMounted,
  playOnMountedPlayer,
  takeArrival,
  tuneInOnArrival,
} from '../src/lib/remote-play.ts';

const NIGHT = {
  url: 'https://radio.example.com',
  name: 'Night Shift',
  lastUsed: 2,
};
const WAVE = {
  url: 'https://www.getsubwave.com',
  name: 'SUB/WAVE',
  lastUsed: 1,
};
const DEADLINE = 1_000_000;

interface Opts {
  mounted?: boolean;
  /** The mounted player has a station to load (the claim returns true). */
  playerTakes?: boolean;
  /** The mounted player reaches the new station on a switch. */
  arrives?: boolean;
  onAir?: boolean;
  hasStream?: boolean;
  active?: string | null;
  plays?: boolean;
}

function intents(o: Opts = {}) {
  const calls: string[] = [];
  const onAirStates: boolean[] = [];
  const arrivalWaits: number[] = [];
  let active = o.active === undefined ? NIGHT.url : o.active;
  const deps: TuneDeps = {
    loadStore: async () => ({ activeStation: active, recents: [NIGHT, WAVE] }),
    setActiveStation: async (ref) => {
      active = ref.url;
      calls.push(`store ${ref.name}`);
    },
    announceSwitch: () => calls.push('announce'),
    onAir: async () => o.onAir ?? false,
    playerMounted: () => o.mounted ?? false,
    playOnMountedPlayer: () => {
      if (!(o.mounted && (o.playerTakes ?? true))) return false;
      calls.push('player tunes in');
      return true;
    },
    tuneInOnArrival: (base, timeoutMs) => {
      calls.push(`arm ${base}`);
      arrivalWaits.push(timeoutMs);
      return {
        taken: Promise.resolve(o.arrives ?? true),
        cancel: () => calls.push('disarm'),
      };
    },
    hasStream: () => o.hasStream ?? false,
    reloadLast: async () => {
      calls.push('direct reload');
    },
    teardown: async () => {
      calls.push('teardown');
    },
    activeStation: async () =>
      active
        ? {
            name: [NIGHT, WAVE].find((s) => s.url === active)?.name ?? null,
            load: async () => {
              calls.push(`direct load ${active}`);
            },
          }
        : null,
    startAndWait: async (start, deadline) => {
      assert.equal(deadline, DEADLINE);
      try {
        await start();
      } catch {
        return false;
      }
      return o.plays ?? true;
    },
    tuneOut: async () => {
      calls.push('tune out');
    },
    setOnAir: (on) => onAirStates.push(on),
    log: () => {},
  };
  return { deps, calls, onAirStates, arrivalWaits };
}

test('with the player mounted, a tune-in is handed to it, never loaded directly', async () => {
  for (const hasStream of [true, false]) {
    const s = intents({ mounted: true, hasStream });
    assert.deepEqual(await tuneIn(s.deps, undefined, DEADLINE), { ok: true });
    assert.deepEqual(s.calls, ['player tunes in']);
    assert.deepEqual(s.onAirStates, [true]);
  }
});

test('with no player mounted, the intent loads the stream itself', async () => {
  const warm = intents({ hasStream: true });
  await tuneIn(warm.deps, undefined, DEADLINE);
  assert.deepEqual(warm.calls, ['direct reload']);

  const cold = intents();
  assert.deepEqual(await tuneIn(cold.deps, undefined, DEADLINE), { ok: true });
  assert.deepEqual(cold.calls, [`direct load ${NIGHT.url}`]);
  assert.deepEqual(cold.onAirStates, [true]);
});

test('a mounted player with no station leaves the load to the intent', async () => {
  const s = intents({ mounted: true, playerTakes: false });
  await tuneIn(s.deps, undefined, DEADLINE);
  assert.deepEqual(s.calls, [`direct load ${NIGHT.url}`]);
});

test('a stream already on air is left alone, and the control says so', async () => {
  const s = intents({ mounted: true, onAir: true });
  assert.deepEqual(await tuneIn(s.deps, undefined, DEADLINE), { ok: true });
  assert.deepEqual(s.calls, []);
  assert.deepEqual(s.onAirStates, [true]);
});

test('naming the station already active tunes in to it without a switch', async () => {
  const s = intents({ mounted: true });
  await tuneIn(s.deps, `${NIGHT.url}/`, DEADLINE);
  assert.deepEqual(s.calls, ['player tunes in']);
});

test('a switch with the player mounted lets the player tune in on the new station', async () => {
  const s = intents({ mounted: true });
  assert.deepEqual(await tuneIn(s.deps, WAVE.url, DEADLINE), { ok: true });
  // Armed before StationContext hears of it; no teardown or load here.
  assert.deepEqual(s.calls, ['store SUB/WAVE', `arm ${WAVE.url}`, 'announce', 'disarm']);
  assert.deepEqual(s.onAirStates, [true]);
});

test('a switch stays armed for the whole budget, so a slow render still tunes in', async () => {
  // A CarPlay or Android Auto pick with the phone locked: StationContext's
  // re-render can land after ARRIVAL_WAIT_MS, and a lapsed arrival leaves the
  // player on the new station, silent, until the driver presses Play.
  const s = intents({ mounted: true });
  const deadline = Date.now() + CAR_PICK_BUDGET_MS;
  s.deps.startAndWait = async (start) => {
    await start();
    return true;
  };
  assert.deepEqual(await tuneIn(s.deps, WAVE.url, deadline), { ok: true });
  assert.equal(s.arrivalWaits.length, 1);
  assert.ok(s.arrivalWaits[0] > ARRIVAL_WAIT_MS);
  assert.ok(s.arrivalWaits[0] <= CAR_PICK_BUDGET_MS);

  // A budget already spent still gives the player the usual render's time.
  const late = intents({ mounted: true });
  await tuneIn(late.deps, WAVE.url, DEADLINE);
  assert.deepEqual(late.arrivalWaits, [ARRIVAL_WAIT_MS]);
});

test('a switch the player never reaches is a failure, and the control is the player’s', async () => {
  const s = intents({ mounted: true, arrives: false });
  const reply = await tuneIn(s.deps, WAVE.url, DEADLINE);
  assert.equal(reply.ok, false);
  assert.match(reply.message ?? '', /SUB\/WAVE/);
  assert.ok(!s.calls.some((c) => c.startsWith('direct')));
  assert.deepEqual(s.onAirStates, []);
});

test('a switch with no player mounted loads the new station, then tells StationContext', async () => {
  const s = intents();
  assert.deepEqual(await tuneIn(s.deps, WAVE.url, DEADLINE), { ok: true });
  assert.deepEqual(s.calls, ['store SUB/WAVE', 'teardown', `direct load ${WAVE.url}`, 'announce']);
});

test('a stream that never starts is reported, and the control turns off with no player', async () => {
  const s = intents({ plays: false });
  const reply = await tuneIn(s.deps, undefined, DEADLINE);
  assert.equal(reply.ok, false);
  assert.match(reply.message ?? '', /Night Shift/);
  assert.equal(reply.reason, 'unreachable');
  assert.equal(reply.station, 'Night Shift');
  assert.deepEqual(s.onAirStates, [false]);
});

test('an unsaved station or no station at all is said, and nothing loads', async () => {
  const unsaved = intents();
  assert.deepEqual(await tuneIn(unsaved.deps, 'https://elsewhere.example.com', DEADLINE), {
    ok: false,
    message: NOT_SAVED_MESSAGE,
    reason: 'not-saved',
  });
  const none = intents({ active: null });
  assert.deepEqual(await tuneIn(none.deps, undefined, DEADLINE), {
    ok: false,
    message: NO_STATION_MESSAGE,
    reason: 'no-station',
  });
  assert.deepEqual([...unsaved.calls, ...none.calls], []);
});

test('a tune-out stops the player and turns the control off', async () => {
  const s = intents({ mounted: true });
  assert.deepEqual(await tuneOut(s.deps), { ok: true });
  assert.deepEqual(s.calls, ['tune out']);
  assert.deepEqual(s.onAirStates, [false]);
});

function claim(t: TestContext, handler: () => boolean) {
  t.after(claimRemotePlay(handler));
}

test('the mounted player’s claim takes an intent’s tune-in', (t) => {
  assert.equal(playerMounted(), false);
  assert.equal(playOnMountedPlayer(), false);
  let plays = 0;
  claim(t, () => {
    plays += 1;
    return true;
  });
  assert.equal(playerMounted(), true);
  assert.equal(playOnMountedPlayer(), true);
  assert.equal(plays, 1);
});

test('the player takes a switch once, only on the station it was armed for', async () => {
  const arrival = tuneInOnArrival('https://www.getsubwave.com', 10_000);
  assert.equal(takeArrival('https://radio.example.com'), false);
  assert.equal(takeArrival('https://www.getsubwave.com/'), true);
  assert.equal(takeArrival('https://www.getsubwave.com'), false);
  assert.equal(await arrival.taken, true);
});

test('a newer switch replaces an older one, and a cancelled one is not taken', async () => {
  const older = tuneInOnArrival('https://radio.example.com', 10_000);
  const newer = tuneInOnArrival('https://www.getsubwave.com', 10_000);
  assert.equal(await older.taken, false);
  assert.equal(takeArrival('https://radio.example.com'), false);
  newer.cancel();
  assert.equal(await newer.taken, false);
  assert.equal(takeArrival('https://www.getsubwave.com'), false);
});

test('an arrival the player never reaches lapses at its cap', async () => {
  const arrival = tuneInOnArrival('https://www.getsubwave.com', 5);
  assert.equal(await arrival.taken, false);
  assert.equal(takeArrival('https://www.getsubwave.com'), false);
});

test('the answer is due a margin before the bridge stops waiting', () => {
  assert.equal(intentDeadline(20_000, 3_000), 20_000 - REPLY_MARGIN_MS);
  // A binary that sends none: the worst case, a whole ack window spent booting.
  assert.equal(intentDeadline(undefined, 3_000), 3_000 + FALLBACK_BUDGET_MS - REPLY_MARGIN_MS);
  assert.equal(intentDeadline(Number.NaN, 3_000), 3_000 + FALLBACK_BUDGET_MS - REPLY_MARGIN_MS);
  // A deadline far ahead (a clock change) is capped.
  assert.ok(intentDeadline(10_000_000, 3_000) <= 3_000 + 30_000);
  assert.equal(timeLeft(10, 25), 0);
  assert.equal(timeLeft(25, 10), 15);
});

test('within gives the work’s answer, or TIMED_OUT once the wait ends first', async () => {
  assert.equal(await within(Promise.resolve('done'), new Promise(() => {})), 'done');
  assert.equal(await within(new Promise(() => {}), Promise.resolve()), TIMED_OUT);
});

test('a station asked for by name tunes in to it, through the mounted player', async () => {
  const s = intents({ mounted: true, active: WAVE.url });
  assert.deepEqual(await tuneInByName(s.deps, 'night shift', DEADLINE), {
    ok: true,
  });
  assert.deepEqual(s.calls, ['store Night Shift', `arm ${NIGHT.url}`, 'announce', 'disarm']);
});

test('a name that matches nothing, or a generic word, tunes in to the station listened to last', async () => {
  for (const query of ['jazz fm', 'radio']) {
    const s = intents({ mounted: true });
    assert.deepEqual(await tuneInByName(s.deps, query, DEADLINE), { ok: true });
    assert.deepEqual(s.calls, ['player tunes in'], query);
  }
});

test('with no player mounted, a station asked for by name is loaded directly', async () => {
  const s = intents();
  await tuneInByName(s.deps, 'Night Shift', DEADLINE);
  assert.deepEqual(s.calls, [`direct load ${NIGHT.url}`]);
});

// Android Auto: a pick, a voice search and a prepared pick's Play, wired as
// service.ts wires them, never load past the mounted player.
function carPicks(s: ReturnType<typeof intents>, now: number) {
  const logged: string[] = [];
  const shown: string[] = [];
  const car = createCarPicks(
    (line) => logged.push(line),
    () => now,
    {
      show: (e) => shown.push(`${e.kind}: ${e.message}`),
      clear: () => shown.push('clear'),
      locked: async () => false,
    },
  );
  const byId = (id: string) => ({
    label: `pick ${id}`,
    tune: (deadline: number) => tuneIn(s.deps, id, deadline),
  });
  const byName = (query: string) => ({
    label: `search "${query}"`,
    tune: (deadline: number) => tuneInByName(s.deps, query, deadline),
  });
  return { car, byId, byName, logged, shown };
}

test('car picks go through the mounted player: by id, by voice, and a prepared Play', async () => {
  const now = DEADLINE - CAR_PICK_BUDGET_MS;

  const id = intents({ mounted: true });
  await carPicks(id, now).car.pick(carPicks(id, now).byId(WAVE.url), true);
  assert.deepEqual(id.calls, ['store SUB/WAVE', `arm ${WAVE.url}`, 'announce', 'disarm']);

  const voice = intents({ mounted: true });
  const v = carPicks(voice, now);
  await v.car.pick(v.byName('night shift'), true);
  assert.deepEqual(voice.calls, ['player tunes in']);

  const prepared = intents({ mounted: true });
  const p = carPicks(prepared, now);
  await p.car.pick(p.byId(WAVE.url), false);
  assert.deepEqual(prepared.calls, [], 'a prepare loads nothing');
  assert.equal(p.car.playPrepared(), true);
  for (let i = 0; i < 10; i++) await Promise.resolve();
  assert.deepEqual(prepared.calls, ['store SUB/WAVE', `arm ${WAVE.url}`, 'announce', 'disarm']);
  assert.deepEqual(
    [...id.calls, ...voice.calls, ...prepared.calls].filter((c) => c.startsWith('direct')),
    [],
  );
});

test('a car pick its station refuses is logged with the reason', async () => {
  const s = intents({ mounted: true });
  const c = carPicks(s, DEADLINE - CAR_PICK_BUDGET_MS);
  await c.car.pick(c.byId('https://unknown.example.com'), true);
  assert.deepEqual(c.logged, [
    `car pick https://unknown.example.com refused: ${NOT_SAVED_MESSAGE}`,
    'car error shown: not-saved',
  ]);
  assert.deepEqual(c.shown, [
    'clear',
    "not-saved: That station isn't saved. When it's safe, add it in SUB/WAVE on your phone.",
  ]);
});

test('a car pick whose stream never starts names the station in the car', async () => {
  const s = intents({ plays: false });
  const c = carPicks(s, DEADLINE - CAR_PICK_BUDGET_MS);
  await c.car.pick(c.byName(''), true);
  assert.deepEqual(c.shown, [
    'clear',
    "unreachable: Couldn't reach Night Shift. Try again in a moment.",
  ]);
});
