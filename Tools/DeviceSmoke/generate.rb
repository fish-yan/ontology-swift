gem 'xcodeproj', '= 1.25.1'
require 'xcodeproj'
require 'fileutils'

# This generator prepares an unsigned, isolated test app only.
source = File.expand_path(__dir__)
sdk = File.expand_path('../..', source)
output = File.expand_path(ARGV.fetch(0))
abort 'Output already exists' if File.exist?(output)
FileUtils.mkdir_p(output)
project = Xcodeproj::Project.new(File.join(output, 'DeviceSmoke.xcodeproj'))
target = project.new_target(:application, 'DeviceSmoke', :ios, '16.0')
target.add_file_references([project.main_group.new_file(File.join(source, 'DeviceSmoke.swift'))])
package = project.new(Xcodeproj::Project::Object::XCLocalSwiftPackageReference)
package.relative_path = sdk
project.root_object.package_references << package
product = project.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
product.package = package
product.product_name = 'OntSDK'
target.package_product_dependencies << product
link = project.new(Xcodeproj::Project::Object::PBXBuildFile)
link.product_ref = product
target.frameworks_build_phase.files << link
target.build_configurations.each do |configuration|
  configuration.build_settings.merge!({
    'SWIFT_VERSION' => '6.0',
    'SWIFT_STRICT_CONCURRENCY' => 'complete',
    'SWIFT_DEFAULT_ACTOR_ISOLATION' => 'nonisolated',
    'PRODUCT_BUNDLE_IDENTIFIER' => 'org.ontsdk.tests.DeviceSmoke',
    'CODE_SIGNING_ALLOWED' => 'NO',
    'GENERATE_INFOPLIST_FILE' => 'NO',
    'INFOPLIST_FILE' => File.join(source, 'Info.plist'),
    'TARGETED_DEVICE_FAMILY' => '1,2',
    'SUPPORTED_PLATFORMS' => 'iphoneos iphonesimulator'
  })
end
project.save
scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(target)
scheme.set_launch_target(target)
scheme.save_as(project.path, 'DeviceSmoke', true)
puts project.path
