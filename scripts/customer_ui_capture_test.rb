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
