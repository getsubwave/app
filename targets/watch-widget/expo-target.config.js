/** @type {import('@bacons/apple-targets/app.plugin').ConfigFunction} */
// The watch face complication and Smart Stack widget: a way into the watch app
// (targets/watch/). It shows the SUB/WAVE mark and never a track, because a
// complication is refreshed a few times an hour at best and one that named a
// song would usually name the wrong one.
module.exports = () => ({
  type: 'watch-widget',
  // No slash, for the reason the Live Activity's name has none.
  name: 'SUBWAVEWatchWidget',
  displayName: 'SUB/WAVE',
  // A watch extension's id must begin with its watch app's.
  bundleIdentifier: '.watchkitapp.widget',
  deploymentTarget: '11.0',
  colors: {
    $accent: '#D94B2A',
    $widgetBackground: '#100e0c',
  },
});
