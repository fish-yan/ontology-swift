# Generate the checked-in app project, or an isolated test copy with a local peer.
gem 'xcodeproj', '= 1.25.1'
require 'xcodeproj'
require 'pathname'
require 'fileutils'

source = File.expand_path(__dir__)
sdk = File.expand_path('../..', source)
output = ARGV[0] ? File.expand_path(ARGV[0]) : source
FileUtils.mkdir_p(output)
project = Xcodeproj::Project.new(File.join(output, 'OntologyDemo.xcodeproj'))
project.root_object.attributes['LastUpgradeCheck'] = '1640'
relative = ->(path) { Pathname.new(path).relative_path_from(Pathname.new(output)).to_s }
app = project.new_target(:application, 'OntologyDemo', :ios, '16.0')
# Test tooling minimum is independent of the app's iOS16 deployment baseline.
platform = IO.popen(['xcrun', '--sdk', 'iphonesimulator', '--show-sdk-platform-path'], &:read).strip
minimums = %w[Testing XCTest].map do |name|
  info = File.join(platform, 'Developer/Library/Frameworks', "#{name}.framework/Info.plist")
  value = IO.popen(['plutil', '-extract', 'MinimumOSVersion', 'raw', '-o', '-', info], &:read).strip
  raise 'Cannot inspect test framework minimum' unless $?.success?
  Gem::Version.new(value)
end
minimum = ([Gem::Version.new('16.0')] + minimums).max.to_s
unit = project.new_target(:unit_test_bundle, 'OntologyDemoTests', :ios, minimum)
ui = project.new_target(:ui_test_bundle, 'OntologyDemoUITests', :ios, minimum)
[unit, ui].each { |target| target.add_dependency(app) }
project.root_object.attributes['TargetAttributes'] = {
  unit.uuid => { 'TestTargetID' => app.uuid }, ui.uuid => { 'TestTargetID' => app.uuid }
}
[[app, 'Sources'], [unit, 'Tests'], [ui, 'UITests']].each do |target, directory|
  group = project.main_group.new_group(directory)
  files = Dir.glob(File.join(source, directory, '*.swift')).sort.map { |path| group.new_file(relative.call(path)) }
  target.add_file_references(files)
end
if File.directory?(File.join(source, 'Assets.xcassets'))
  app.resources_build_phase.add_file_reference(project.main_group.new_file(relative.call(File.join(source, 'Assets.xcassets'))))
end
package = project.new(Xcodeproj::Project::Object::XCLocalSwiftPackageReference)
package.relative_path = relative.call(sdk)
project.root_object.package_references << package
product = project.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
product.package = package
product.product_name = 'OntSDK'
app.package_product_dependencies << product
link = project.new(Xcodeproj::Project::Object::PBXBuildFile)
link.product_ref = product
app.frameworks_build_phase.files << link
[app, unit, ui].each do |target|
  target.build_configurations.each do |configuration|
    configuration.build_settings.merge!({
      'SWIFT_VERSION' => '6.0', 'SWIFT_STRICT_CONCURRENCY' => 'complete',
      'SWIFT_DEFAULT_ACTOR_ISOLATION' => 'nonisolated', 'ENABLE_TESTABILITY' => 'YES',
      'PRODUCT_BUNDLE_IDENTIFIER' => "org.ontsdk.demo.#{target.name.downcase}",
      'TARGETED_DEVICE_FAMILY' => '1,2', 'GENERATE_INFOPLIST_FILE' => 'YES',
      'CODE_SIGN_STYLE' => 'Automatic', 'DEVELOPMENT_TEAM' => '',
      'CODE_SIGN_IDENTITY[sdk=iphonesimulator*]' => '-',
      'SWIFT_EMIT_LOC_STRINGS' => 'NO'
    })
  end
end
app.build_configurations.each do |configuration|
  configuration.build_settings.merge!({
    'GENERATE_INFOPLIST_FILE' => 'NO',
    'INFOPLIST_FILE' => relative.call(File.join(source, 'Configuration/Info.plist')),
    'CODE_SIGN_ENTITLEMENTS[sdk=iphonesimulator*]' => relative.call(File.join(source, 'Configuration/Simulator.entitlements'))
  })
  if File.directory?(File.join(source, 'Assets.xcassets'))
    configuration.build_settings['ASSETCATALOG_COMPILER_APPICON_NAME'] = 'AppIcon'
  end
end
unit.build_configurations.each do |configuration|
  configuration.build_settings['TEST_HOST'] = '$(BUILT_PRODUCTS_DIR)/OntologyDemo.app/OntologyDemo'
  configuration.build_settings['BUNDLE_LOADER'] = '$(TEST_HOST)'
end
ui.build_configurations.each do |configuration|
  configuration.build_settings['TEST_TARGET_NAME'] = 'OntologyDemo'
  configuration.build_settings['GENERATE_INFOPLIST_FILE'] = 'NO'
  configuration.build_settings['INFOPLIST_FILE'] = relative.call(File.join(source, 'Configuration/UITests-Info.plist'))
end
project.save
scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(app)
[unit, ui].each { |target| scheme.add_build_target(target, false); scheme.add_test_target(target) }
scheme.set_launch_target(app)
scheme.test_action.build_configuration = 'Debug'
scheme.test_action.should_use_launch_scheme_args_env = false
environment = []
if ENV['ONT_DEMO_TEST_RPC_URL']
  environment << { key: 'ONT_DEMO_TEST_RPC_URL', value: ENV.fetch('ONT_DEMO_TEST_RPC_URL'), enabled: true }
end
if ENV['ONT_DEMO_TEST_NAMESPACE']
  environment << { key: 'ONT_DEMO_TEST_NAMESPACE', value: ENV.fetch('ONT_DEMO_TEST_NAMESPACE'), enabled: true }
end
scheme.test_action.environment_variables = Xcodeproj::XCScheme::EnvironmentVariables.new(environment)
scheme.save_as(project.path, 'OntologyDemo', true)
puts project.path
