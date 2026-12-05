Pod::Spec.new do |s|
  s.name           = 'SubwaveWatchLink'
  s.version        = '1.0.0'
  s.summary        = 'Starts the SUB/WAVE watch link at launch'
  s.description    = 'An app delegate subscriber that activates the WatchConnectivity session as the app launches, so a message from the Apple Watch app is heard even when it is what launched the app.'
  s.author         = 'SUB/WAVE'
  s.homepage       = 'https://www.getsubwave.com'
  s.platforms      = { :ios => '16.4' }
  s.source         = { git: '' }
  s.static_framework = true

  s.dependency 'ExpoModulesCore'

  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES'
  }

  s.source_files = '**/*.{h,m,swift}'
end
