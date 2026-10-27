# Test-only project generator. Requires the already available xcodeproj 1.25.1.
# Generated absolute paths, project, package resolution and signing outputs stay
# under .tools; no application/developer-account configuration is changed.
gem 'xcodeproj', '= 1.25.1'
require 'xcodeproj'
require 'fileutils'
require 'uri'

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

if ENV['ONT_STAGE4_HOSTED'] == '1' || ENV['ONT_STAGE5_HOSTED'] == '1'
  names = %w[TransactionDraftTests TransactionSigningTests TransactionSigningVectors ContractParameterTests NativePayloadTests EthereumTransactionTests TransactionDocumentTests TransactionDocumentVectors]
  tests.add_file_references(names.map { |name| sources.new_file(File.join(root, "Tests/OntMigrationTests/#{name}.swift")) })
  tests.add_file_references([sources.new_file(File.join(__dir__, 'Stage4Bundle.swift'))])
  fixture_path = File.join(root, 'Tests/OntMigrationTests/Fixtures')
  if ENV['ONT_STAGE9_HOSTED'] == '1'
    # Merge only into this generated project, preserving every original fixture.
    combined = File.join(output, 'Fixtures')
    FileUtils.rm_rf(combined)
    FileUtils.cp_r(fixture_path, combined)
    Dir.glob(File.join(root, 'Packages/ont-layer2/Tests/OntLayer2Tests/Fixtures/*')).each do |path|
      raise 'Fixture basename collision' if File.exist?(File.join(combined, File.basename(path)))
      FileUtils.cp_r(path, combined)
    end
    fixture_path = combined
  end
  fixtures = sources.new_file(fixture_path)
  fixtures.last_known_file_type = 'folder'
  tests.resources_build_phase.add_file_reference(fixtures)
end

if ENV['ONT_STAGE5_HOSTED'] == '1'
  names = %w[HTTPClientTests HTTPLoopbackTests NodeClientTests NodeClientVectors BlockWaitTests VMContractTests NativeContractTests OEP4Tests SDKTests HTTPProtocolTests WalletTestStorage]
  tests.add_file_references(names.map { |name| sources.new_file(File.join(root, "Tests/OntMigrationTests/#{name}.swift")) })
  url = URI.parse(ENV.fetch('ONT_HTTP_TEST_URL'))
  raise 'Hosted HTTP tests require the owned loopback server' unless url.scheme == 'http' && url.host == '127.0.0.1' && url.port > 0
end

if ENV['ONT_STAGE6_HOSTED'] == '1'
  raise 'Phase 6 includes prior hosted phases' unless ENV['ONT_STAGE5_HOSTED'] == '1'
  names = %w[ONTIDQueryTests ONTIDOperationTests ONTIDGroupTests ONTIDServiceTests ONTIDDocumentTests GlobalParametersTests NativeAdministrationTests Base64Tests]
  tests.add_file_references(names.map { |name| sources.new_file(File.join(root, "Tests/OntMigrationTests/#{name}.swift")) })
end

if ENV['ONT_STAGE7_HOSTED'] == '1'
  raise 'Phase 7 includes prior hosted phases' unless ENV['ONT_STAGE6_HOSTED'] == '1'
  files = Dir.glob(File.join(root, 'Tests/OntMigrationTests/WebSocket*.swift')).sort
  required = %w[WebSocketTestSupport WebSocketSessionTests WebSocketEventTests WebSocketSubscriptionTests WebSocketMaintenanceTests WebSocketLoopbackTests WebSocketProtocolTests WebSocketPushVectorTests]
  found = files.map { |path| File.basename(path, '.swift') }
  raise 'Missing phase 7 test sources' unless (required - found).empty?
  tests.add_file_references(files.map { |path| sources.new_file(path) })
  url = URI.parse(ENV.fetch('ONT_WEBSOCKET_LOOPBACK_URL'))
  raise 'Hosted WebSocket tests require the owned peer' unless url.scheme == 'ws' && url.host == '127.0.0.1' && url.port > 0
end

if ENV['ONT_STAGE8_HOSTED'] == '1'
  raise 'Phase 8 includes prior hosted phases' unless ENV['ONT_STAGE7_HOSTED'] == '1'
  names = %w[CredentialModelTests CredentialJWTTests CredentialTimeTests CredentialConversionTests CredentialKeyTests CredentialServiceTests CredentialRecordTests CredentialSigningVectors]
  tests.add_file_references(names.map { |name| sources.new_file(File.join(root, "Tests/OntMigrationTests/#{name}.swift")) })
end

if ENV['ONT_STAGE9_HOSTED'] == '1'
  raise 'Phase 9 includes prior hosted phases' unless ENV['ONT_STAGE8_HOSTED'] == '1'
  names = %w[StoreProofTests Layer2ModelSupport Layer2ModelTests Layer2LoopbackTests]
  tests.add_file_references(names.map { |name| sources.new_file(File.join(root, "Packages/ont-layer2/Tests/OntLayer2Tests/#{name}.swift")) })
  %w[ONT_LAYER2_HTTP_LOOPBACK_URL ONT_LAYER2_WEBSOCKET_LOOPBACK_URL].each do |key|
    url = URI.parse(ENV.fetch(key))
    raise 'Hosted Layer2 tests require owned loopback peers' unless %w[http ws].include?(url.scheme) && url.host == '127.0.0.1' && url.port > 0
  end
  layer2_package = project.new(Xcodeproj::Project::Object::XCLocalSwiftPackageReference)
  layer2_package.relative_path = '../../Packages/ont-layer2'
  project.root_object.package_references << layer2_package
  layer2_product = project.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
  layer2_product.package = layer2_package
  layer2_product.product_name = 'OntLayer2'
  tests.package_product_dependencies << layer2_product
  layer2_link = project.new(Xcodeproj::Project::Object::PBXBuildFile)
  layer2_link.product_ref = layer2_product
  tests.frameworks_build_phase.files << layer2_link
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
if ENV['ONT_STAGE5_HOSTED'] == '1'
  host.build_configurations.each do |configuration|
    configuration.build_settings['GENERATE_INFOPLIST_FILE'] = 'NO'
    configuration.build_settings['INFOPLIST_FILE'] = File.join(__dir__, 'HTTPTestHost-Info.plist')
  end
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
test_environment = [{ :key => 'ONT_KEYCHAIN_INTEGRATION', :value => '1', :enabled => true }]
if ENV['ONT_STAGE5_HOSTED'] == '1'
  test_environment << { :key => 'ONT_HTTP_TEST_URL', :value => ENV.fetch('ONT_HTTP_TEST_URL'), :enabled => true }
end
if ENV['ONT_STAGE7_HOSTED'] == '1'
  test_environment << { :key => 'ONT_WEBSOCKET_LOOPBACK_URL', :value => ENV.fetch('ONT_WEBSOCKET_LOOPBACK_URL'), :enabled => true }
end
if ENV['ONT_STAGE9_HOSTED'] == '1'
  %w[ONT_LAYER2_HTTP_LOOPBACK_URL ONT_LAYER2_WEBSOCKET_LOOPBACK_URL].each do |key|
    test_environment << { :key => key, :value => ENV.fetch(key), :enabled => true }
  end
end
scheme.test_action.environment_variables = Xcodeproj::XCScheme::EnvironmentVariables.new(test_environment)
scheme.save_as(project.path, 'KeychainHost', true)
puts project.path
