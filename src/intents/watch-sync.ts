// What the Apple Watch app is handed when it syncs: the saved stations, and
// for each the Station login and station password this iPhone holds. The
// watch reads a station and plays its stream by itself (targets/watch/), with
// no phone in reach, so it needs what this app's own requests carry.
//
// Asked for by the watch over WatchConnectivity, through the App Intents
// bridge (targets/watch/_shared/SubwaveWatchLink.swift), and answered as one
// JSON string. It leaves this process only as that message's reply, which the
// watch files in its keychain: never the application context, never a log.
// Pure, so scripts/watch-sync.test.ts can drive it.

import type { IntentReply } from '../../modules/app-intents';
import {
  authorizationFor,
  splitStationAddress,
  type StationCredentials,
  type StoredStationRef,
} from '../lib/station-credentials';
import { stationsForSiri } from '../lib/station-store';

/** Bumped when a watch app could misread the payload; the watch ignores a
 *  version it does not know (WatchSync in targets/watch/WatchStore.swift). */
export const WATCH_SYNC_VERSION = 1;

export interface WatchSyncStation {
  /** The credential-free base URL, the id Siri and CarPlay use too. */
  id: string;
  name: string;
  /** The Station login as the `Authorization` header every request to the
   *  station sends (loginHeaders). Absent without one. */
  authorization?: string;
  /** The station password, which rides the stream as `?auth=`. Absent
   *  without one: the watch then says to unlock the station on the iPhone. */
  password?: string;
}

export interface WatchSyncPayload {
  v: number;
  active: string | null;
  stations: WatchSyncStation[];
}

export interface WatchSyncDeps {
  loadStore(): Promise<{ activeStation: string | null; recents: StoredStationRef[] }>;
  credentialsFor(base: string): Promise<StationCredentials | null>;
  passwordFor(base: string): Promise<string | null>;
}

/** A keychain read that fails reads as none, as it does at boot
 *  (readActiveStationState): the station still syncs, without its secret. */
export async function watchSyncPayload(deps: WatchSyncDeps): Promise<WatchSyncPayload> {
  const store = await deps.loadStore();
  const stations: WatchSyncStation[] = [];
  for (const { id, name } of stationsForSiri(store.recents)) {
    const credentials = await deps.credentialsFor(id).catch(() => null);
    const password = await deps.passwordFor(id).catch(() => null);
    stations.push({
      id,
      name,
      ...(credentials ? { authorization: authorizationFor(credentials) } : {}),
      ...(password ? { password } : {}),
    });
  }
  return {
    v: WATCH_SYNC_VERSION,
    active: store.activeStation ? splitStationAddress(store.activeStation).base : null,
    stations,
  };
}

export async function watchSync(deps: WatchSyncDeps): Promise<IntentReply> {
  return { ok: true, message: JSON.stringify(await watchSyncPayload(deps)) };
}
