/** @type {import('@bacons/apple-targets/app.plugin').ConfigFunction} */
// The Apple Watch app. React Native does not run on watchOS, so everything in
// this folder is Swift, shares nothing with src/, and ships only in a new
// binary (docs/TESTING.md, Apple Watch).
//
// It reads a station itself (now playing, heart, requests) and plays in one of
// two places: on the iPhone, asked over WatchConnectivity, or on the watch,
// with its own AVPlayer and no phone in reach.
module.exports = () => ({
  type: 'watch',
  // Xcode target name, with no slash for the reason the Live Activity's has
  // none (targets/live-activity/expo-target.config.js).
  name: 'SUBWAVEWatch',
  displayName: 'SUB/WAVE',
  // Apple's convention for a watch app, and what a Live Activity tap needs to
  // find it: the iPhone app's id, then `.watchkitapp`.
  bundleIdentifier: '.watchkitapp',
  // watchOS 11 is where the iPhone's Live Activity reaches the Smart Stack, so
  // the card and the app arrive on the same watches (Series 6 and later).
  deploymentTarget: '11.0',
  icon: '../../assets/icon.png',
  colors: {
    // SUB/WAVE vermilion, the Live Activity's fallback accent.
    $accent: '#D94B2A',
  },
  frameworks: ['SwiftUI', 'WatchConnectivity', 'AVFoundation', 'MediaPlayer'],
});
