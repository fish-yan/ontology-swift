# Test-only project generator. Requires the already available xcodeproj 1.25.1.
# Generated absolute paths, project, package resolution and signing outputs stay
# under .tools; no application/developer-account configuration is changed.
gem 'xcodeproj', '= 1.25.1'
require 'xcodeproj'
require 'fileutils'

root = File.expand_path('../..', __dir__)
output = File.join(root, '.tools', 'KeychainHostProject')
FileUtils.mkdir_p(output)
project = Xcodeproj::Project.new(File.join(output, 'KeychainHost.xcodeproj'))
project.root_object.attributes['LastUpgradeCheck'] = '1640'
host = project.new_target(:application, 'KeychainHost', :ios, '16.0')
# XCTest/Testing are development tools, not shipped SDK dependencies. Respect
# their bundled runtime minimum without changing the SDK or host app baseline.
platform_path = IO.popen(['xcrun', '--sdk', 'iphonesimulator', '--show-sdk-platform-path'], &:read).strip
framework_minimums = ['Testing', 'XCTest'].map do |name|
  info = File.join(platform_path, 'Developer', 'Library', 'Frameworks', "#{name}.framework", 'Info.plist')
  minimum = IO.popen(['plutil', '-extract', 'MinimumOSVersion', 'raw', '-o', '-', info], &:read).strip
  raise "Cannot read #{name} framework minimum" unless $?.success?
  Gem::Version.new(minimum)
end
test_minimum = ([Gem::Version.new('16.0')] + framework_minimums).max.to_s
tests = project.new_target(:unit_test_bundle, 'KeychainHostTests', :ios, test_minimum)
tests.add_dependency(host)
sources = project.main_group.new_group('Test sources')
host.add_file_references([sources.new_file(File.join(__dir__, 'KeychainHostApp.swift'))])
tests.add_file_references([
  sources.new_file(File.join(root, 'Tests/OntMigrationTests/WalletStorageTests.swift')),
  sources.new_file(File.join(__dir__, 'HostedWalletTests.swift'))
])

if ENV['ONT_STAGE4_HOSTED'] == '1'
  names = %w[TransactionDraftTests TransactionSigningTests TransactionSigningVectors ContractParameterTests NativePayloadTests EthereumTransactionTests TransactionDocumentTests TransactionDocumentVectors]
  tests.add_file_references(names.map { |name| sources.new_file(File.join(root, "Tests/OntMigrationTests/#{name}.swift")) })
  tests.add_file_references([sources.new_file(File.join(__dir__, 'Stage4Bundle.swift'))])
  fixtures = sources.new_file(File.join(root, 'Tests/OntMigrationTests/Fixtures'))
  fixtures.last_known_file_type = 'folder'
  tests.resources_build_phase.add_file_reference(fixtures)
end

package = project.new(Xcodeproj::Project::Object::XCLocalSwiftPackageReference)
package.relative_path = '../..'
project.root_object.package_references << package
product = project.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
product.package = package
product.product_name = 'OntSDK'
tests.package_product_dependencies << product
link = project.new(Xcodeproj::Project::Object::PBXBuildFile)
link.product_ref = product
tests.frameworks_build_phase.files << link

[host, tests].each do |target|
  target.build_configurations.each do |configuration|
    configuration.build_settings.merge!({
      'SWIFT_VERSION' => '6.0',
      'SWIFT_STRICT_CONCURRENCY' => 'complete',
      'SWIFT_DEFAULT_ACTOR_ISOLATION' => 'nonisolated',
      'GENERATE_INFOPLIST_FILE' => 'YES',
      'CODE_SIGN_STYLE' => 'Manual',
      'CODE_SIGN_IDENTITY' => '-',
      'PRODUCT_BUNDLE_IDENTIFIER' => "org.ont-sdk.tests.#{target.name}",
      'TARGETED_DEVICE_FAMILY' => '1,2'
    })
  end
end
host.build_configurations.each do |configuration|
  configuration.build_settings['CODE_SIGN_ENTITLEMENTS'] = File.join(__dir__, 'KeychainHost.entitlements')
  configuration.build_settings['INFOPLIST_KEY_UIApplicationSceneManifest_Generation'] = 'YES'
  configuration.build_settings['INFOPLIST_KEY_UILaunchScreen_Generation'] = 'YES'
end
tests.build_configurations.each do |configuration|
  configuration.build_settings['TEST_HOST'] = '$(BUILT_PRODUCTS_DIR)/KeychainHost.app/KeychainHost'
  configuration.build_settings['BUNDLE_LOADER'] = '$(TEST_HOST)'
end
project.save
scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(host)
scheme.add_build_target(tests, false)
scheme.add_test_target(tests)
scheme.set_launch_target(host)
scheme.test_action.build_configuration = 'Debug'
scheme.test_action.should_use_launch_scheme_args_env = false
scheme.test_action.environment_variables = Xcodeproj::XCScheme::EnvironmentVariables.new([
  { :key => 'ONT_KEYCHAIN_INTEGRATION', :value => '1', :enabled => true }
])
scheme.save_as(project.path, 'KeychainHost', true)
puts project.path
