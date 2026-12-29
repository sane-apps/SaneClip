# frozen_string_literal: true

require_relative 'customer_ui_action_sweep'

record = { 'executable_sha256' => 'a' * 64, 'sha256' => 'b' * 64, 'captured_at' => 100 }
check = ->(r) { CustomerUIActionSweep.check_capture!(r, 'b' * 64, 'a' * 64, now: 120) }
check.call(record)
[record.merge('executable_sha256' => 'c' * 64), record.merge('sha256' => 'd' * 64),
 record.merge('captured_at' => -50_000), record.merge('captured_at' => 121)].each do |bad|
  begin
    check.call(bad)
  rescue RuntimeError => e
    raise unless e.message.start_with?('Screenshot is stale')
    next
  end
  abort 'Invalid capture was accepted'
end
puts 'Capture validation passed (1 current and 4 invalid)'

lane = CustomerUIActionSweep.method(:lane_for)
raise 'Direct lane changed' unless lane.call(['--macos-direct']) == ['macos-direct', nil]
raise 'Store lane changed' unless lane.call(['--mac-app-store', 'a.pkg']) == ['mac-app-store', 'a.pkg']
raise 'Unnamed lane accepted' if [[], ['--mac-app-store'], ['--ios'], ['--macos-direct', 'a.pkg']].any? { |args| lane.call(args) }

Dir.mktmpdir do |dir|
  signed = lambda do |source, id|
    copy = File.join(dir, id)
    FileUtils.cp(source, copy)
    system('/usr/bin/codesign', '--force', '--sign', '-', '--identifier', id, copy, err: File::NULL) ||
      abort('Could not sign the fixture')
    copy
  end
  first = signed.call('/usr/bin/true', 'fixture.first')
  second = signed.call('/usr/bin/true', 'fixture.second.signature')
  raise 'Fixtures must differ before signatures are removed' if FileUtils.identical?(first, second)
  CustomerUIActionSweep.check_same_code!(first, second)
  begin
    CustomerUIActionSweep.check_same_code!(first, signed.call('/usr/bin/false', 'fixture.third'))
    abort 'Different code was accepted'
  rescue RuntimeError => e
    raise unless e.message.start_with?('The surveyed app is not')
  end
end
puts 'App Store lane validation passed (same code accepted, different code and unnamed lanes refused)'
