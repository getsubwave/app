// The Apple Watch app's sync (src/intents/watch-sync.ts), and the strings its
// Swift shares with JS by name. The watch app is a second codebase
// (targets/watch/), so a rename on one side breaks nothing at build time: the
// watch just stops hearing the iPhone.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { WATCH_SYNC_VERSION, watchSync, watchSyncPayload } from '../src/intents/watch-sync.ts';

const ROOT = path.join(import.meta.dirname, '..');
const read = (file: string) => readFileSync(path.join(ROOT, file), 'utf8');

const store = {
  activeStation: 'https://night.example',
  recents: [
    { url: 'https://night.example', name: 'Night Shift' },
    { url: 'https://open.example/', name: '' },
    { url: 'https://locked.example', name: 'Locked' },
  ],
};

function deps(over: Partial<Parameters<typeof watchSyncPayload>[0]> = {}) {
  return {
    loadStore: async () => store,
    credentialsFor: async (base: string) =>
      base === 'https://night.example' ? { username: 'dj', password: 'pa:ss' } : null,
    passwordFor: async (base: string) => (base === 'https://locked.example' ? 'letmein' : null),
    ...over,
  };
}

test('each saved station carries only the secrets this iPhone holds for it', async () => {
  const payload = await watchSyncPayload(deps());
  assert.equal(payload.v, WATCH_SYNC_VERSION);
  assert.equal(payload.active, 'https://night.example');
  assert.deepEqual(payload.stations, [
    {
      id: 'https://night.example',
      name: 'Night Shift',
      authorization: `Basic ${Buffer.from('dj:pa:ss').toString('base64')}`,
    },
    // A station saved without a name goes by its host, as it does for Siri.
    { id: 'https://open.example', name: 'open.example' },
    { id: 'https://locked.example', name: 'Locked', password: 'letmein' },
  ]);
});

test('the active station is its credential-free base', async () => {
  const payload = await watchSyncPayload(
    deps({
      loadStore: async () => ({
        activeStation: 'https://dj:secret@night.example/',
        recents: store.recents,
      }),
    }),
  );
  assert.equal(payload.active, 'https://night.example');
  assert.ok(!JSON.stringify(payload.active).includes('secret'));
});

test('a keychain read that fails syncs the station without its secret', async () => {
  const payload = await watchSyncPayload(
    deps({
      credentialsFor: async () => {
        throw new Error('keychain locked');
      },
      passwordFor: async () => {
        throw new Error('keychain locked');
      },
    }),
  );
  assert.deepEqual(
    payload.stations.map((s) => Object.keys(s)),
    [
      ['id', 'name'],
      ['id', 'name'],
      ['id', 'name'],
    ],
  );
});

test('no saved stations is an empty list, not a failure', async () => {
  const reply = await watchSync(deps({ loadStore: async () => ({ activeStation: null, recents: [] }) }));
  assert.equal(reply.ok, true);
  assert.deepEqual(JSON.parse(reply.message ?? ''), { v: WATCH_SYNC_VERSION, active: null, stations: [] });
});

test('the watch decodes the version and fields the iPhone sends', () => {
  const store = read('targets/watch/WatchStore.swift');
  const version = /struct WatchSync[\s\S]*?static let version = (\d+)/.exec(store)?.[1];
  assert.equal(Number(version), WATCH_SYNC_VERSION, 'WatchSync.version and WATCH_SYNC_VERSION differ');
  const station = /struct WatchSync[\s\S]*?struct Station: Decodable \{([\s\S]*?)\}/.exec(store)?.[1] ?? '';
  for (const field of ['id', 'name', 'authorization', 'password']) {
    assert.match(station, new RegExp(`let ${field}:`), `WatchSync.Station has no ${field}`);
  }
});

test('the sync action has the same name in Swift, the bridge and the handlers', () => {
  assert.match(read('targets/live-activity/_shared/SubwaveIntentBridge.swift'), /case watchSync\b/);
  assert.match(read('targets/watch/_shared/SubwaveWatchLink.swift'), /perform\(\.watchSync\)/);
  assert.match(read('src/intents/handlers.ts'), /case 'watchSync':/);
});

test('the launch hook names the class the app target declares', () => {
  const declared = /@objc\((\w+)\)\s*final class WatchLink/.exec(
    read('targets/watch/_shared/SubwaveWatchLink.swift'),
  )?.[1];
  assert.ok(declared, 'WatchLink has no @objc name');
  const subscriber = read('modules/watch-link/ios/SubwaveWatchLinkSubscriber.swift');
  assert.match(subscriber, new RegExp(`NSClassFromString\\("${declared}"\\)`));
  assert.match(subscriber, /NSSelectorFromString\("start"\)/);
  assert.match(read('targets/watch/_shared/SubwaveWatchLink.swift'), /@objc static func start\(\)/);
});

test("the watch's first station is the app's featured one", () => {
  const featured = JSON.parse(read('app.json')).expo.extra.featuredStation;
  const swift = /static let featured = WatchStation\(id: "([^"]+)", name: "([^"]+)"\)/.exec(
    read('targets/watch/WatchStore.swift'),
  );
  assert.deepEqual([swift?.[1], swift?.[2]], [featured.url, featured.name]);
});

test('the watch app is the iPhone app\'s id plus .watchkitapp, and names the Live Activity', () => {
  // A Live Activity tap on the watch opens this app only under that id, and
  // only for the attribute types its Info.plist lists.
  assert.match(read('targets/watch/expo-target.config.js'), /bundleIdentifier: '\.watchkitapp'/);
  const attributes = /struct (\w+): ActivityAttributes/.exec(
    read('targets/live-activity/SubwaveLiveAttributes.swift'),
  )?.[1];
  assert.ok(attributes, 'no ActivityAttributes type found');
  assert.match(read('targets/watch/Info.plist'), new RegExp(`<string>${attributes}</string>`));
});

test('the watch app keeps its hand-written Info.plist', () => {
  // Every other target's Info.plist is generated and gitignored. This one is
  // tracked, because the plugin's default for a watch app is empty: without
  // these keys the stream stops when the wrist drops, and an http:// station
  // never loads.
  const plist = read('targets/watch/Info.plist');
  assert.match(plist, /<key>WKApplication<\/key>\s*<true\/>/);
  assert.match(plist, /<key>UIBackgroundModes<\/key>\s*<array>\s*<string>audio<\/string>/);
  assert.match(plist, /<key>NSAllowsArbitraryLoads<\/key>\s*<true\/>/);
  assert.match(read('.gitignore'), /^!targets\/watch\/Info\.plist$/m);
});

test('the watch plays only the mounts AVPlayer can, with MP3 as the floor', () => {
  // streamFormat.ts: iOS gets MP3 and AAC; Opus and FLAC come in Ogg.
  const formats = /enum WatchStreamFormat: String \{([\s\S]*?)\n\}/.exec(
    read('targets/watch/StationClient.swift'),
  )?.[1];
  assert.deepEqual([...(formats ?? '').matchAll(/case (\w+)/g)].map((m) => m[1]), ['mp3', 'aac']);
  // AAC only on a station whose feed says so, and never without MP3 behind it.
  assert.match(
    read('targets/watch/WatchModel.swift'),
    /servesAAC\.contains\(activeID\) \? \[\.aac, \.mp3\] : \[\.mp3\]/,
  );
});

test('the watch has no skip, and no stream probe', () => {
  const player = read('targets/watch/WatchPlayer.swift');
  for (const command of ['nextTrackCommand', 'previousTrackCommand', 'skipForwardCommand', 'skipBackwardCommand']) {
    assert.doesNotMatch(player, new RegExp(`${command}\\.addTarget`), `${command} has a handler`);
  }
  // Only the player opens the stream: a read of it by the client would count
  // a listener, so the client builds the URL and never uses it.
  const uses = read('targets/watch/StationClient.swift').match(/\bstreamURL\b/g) ?? [];
  assert.equal(uses.length, 1, 'StationClient reads its own stream URL');
});
