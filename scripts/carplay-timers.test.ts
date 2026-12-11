// ScreenOffTimers (targets/live-activity/_shared/SubwaveCarPlay.swift) keeps JS
// timers running while SUB/WAVE is on the car's screen behind a locked phone.
// React Native core is a prebuilt framework, so it reaches RCTTiming by three
// selector STRINGS instead of a patch. A React Native upgrade that renames one
// builds and runs, and the car's Now Playing goes back to freezing until the
// phone is unlocked. These fail first; on failure, change the Swift to follow
// React Native rather than changing the test.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import test from 'node:test';

const ROOT = path.join(import.meta.dirname, '..');
const RN = path.join(ROOT, 'node_modules/react-native');
const swift = readFileSync(
  path.join(ROOT, 'targets/live-activity/_shared/SubwaveCarPlay.swift'),
  'utf8',
);
const timing = readFileSync(path.join(RN, 'React/CoreModules/RCTTiming.mm'), 'utf8');

test('RCTTiming still has the two methods its app notifications call', () => {
  for (const name of ['appDidMoveToBackground', 'appDidMoveToForeground']) {
    assert.ok(swift.includes(`send("${name}")`), `the Swift no longer sends ${name}`);
    assert.match(timing, new RegExp(`^- \\(void\\)${name}$`, 'm'), `RCTTiming has no -${name}`);
  }
  // Background means NSTimer, which is the whole point of sending it.
  assert.match(
    timing,
    /if \(_inBackground\) \{\s*if \(timerCount\) \{\s*\[self scheduleSleepTimer:nextScheduledTarget\];/,
    'RCTTiming no longer moves its timers to an NSTimer in the background',
  );
});

test('RCTTiming is still found through setPauseCallback:', () => {
  assert.ok(swift.includes('NSSelectorFromString("setPauseCallback:")'));
  assert.ok(swift.includes('NSClassFromString("RCTTiming")'));
  assert.match(timing, /^@implementation RCTTiming\b/m);
  assert.match(
    timing,
    /@synthesize pauseCallback = _pauseCallback;/,
    'RCTTiming no longer synthesizes pauseCallback, so it has no setPauseCallback: to hook',
  );
  const displayLink = readFileSync(path.join(RN, 'React/Base/RCTDisplayLink.m'), 'utf8');
  assert.match(
    displayLink,
    /observer\.pauseCallback = \^\{/,
    'RCTDisplayLink no longer sets pauseCallback when it starts driving a module',
  );
  const instance = readFileSync(
    path.join(RN, 'ReactCommon/react/runtime/platform/ios/ReactCommon/RCTInstance.mm'),
    'utf8',
  );
  assert.match(
    instance,
    /registerModuleForFrameUpdates:timing/,
    'bridgeless React Native no longer drives RCTTiming from RCTDisplayLink',
  );
});

test('both scene delegates install it before React Native can start', () => {
  const car = swift.indexOf('ScreenOffTimers.install()');
  const boot = swift.indexOf('ReactBoot.startIfNeeded()');
  assert.ok(car !== -1 && car < boot, 'the CarPlay delegate must install before ReactBoot');

  const phone = swift.slice(swift.indexOf('final class PhoneSceneDelegate'));
  const install = phone.indexOf('ScreenOffTimers.install()');
  const start = phone.indexOf('super.scene(scene, willConnectTo');
  assert.ok(install !== -1 && install < start, 'the phone delegate must install before super');
});
