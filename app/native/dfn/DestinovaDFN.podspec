# Links DeepFilterNet (out/ios/libdestinova_dfn.a, made by build-ios.sh) into the iPhone app. MicCleanup.m includes
# dfn.h itself.
Pod::Spec.new do |s|
  s.name = 'DestinovaDFN'
  s.version = '0.1.0'
  s.summary = 'DeepFilterNet 3 noise suppression for the microphone'
  s.homepage = 'https://github.com/Rikorose/DeepFilterNet'
  s.license = { :type => 'MIT' }
  s.author = 'Destinova'
  s.source = { :path => '.' }
  s.platform = :ios, '15.0'
  s.vendored_libraries = 'out/ios/libdestinova_dfn.a'
  s.preserve_paths = 'dfn.h'
  s.frameworks = 'Security'
end
