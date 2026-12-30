#!/usr/bin/env ruby
# frozen_string_literal: true

require 'digest'
require 'fileutils'
require 'json'
require 'open3'
require 'socket'
require 'time'
require 'tmpdir'
require 'yaml'

class CustomerUIActionSweep
  PROJECT_ROOT = File.expand_path('..', __dir__)
  OUTPUT_DIR = File.join(PROJECT_ROOT, 'outputs', 'customer-ui')
  RECEIPT_PATH = File.join(PROJECT_ROOT, '.sane', 'customer_ui_action_receipt.json')
  MIRROR_RECEIPT_PATH = File.join(PROJECT_ROOT, 'outputs', 'customer_ui_action_receipt.json')
  MANIFEST_PATH = File.join(PROJECT_ROOT, 'Tests', 'CustomerUIActions.yml')
  SANEMASTER = File.join(PROJECT_ROOT, 'scripts', 'SaneMaster.rb')
  APP_NAME = 'SaneClip'
  AI_RUNTIME_TRAVERSAL_PATH = File.join(
    PROJECT_ROOT,
    'outputs',
    'customer-ui',
    'ai-proof',
    'runtime-traversal.json'
  )

  MAC_VERSION = YAML.safe_load(File.read(File.join(PROJECT_ROOT, 'project.yml')), aliases: true)
                    .fetch('targets').fetch('SaneClip').fetch('settings').fetch('base').fetch('MARKETING_VERSION')
  ACTION_GUARDS = {
    'status-menu-dock-core-actions' => [
      ['SaneClipApp.swift', 'func applicationDockMenu(_: NSApplication) -> NSMenu?'],
      ['SaneClipAppDelegate+Menus.swift', 'buildContextMenu()'],
      ['SaneClipAppDelegate+Menus.swift', 'CaptureWorkflow.screenshot.menuTitle'],
      ['SaneClipApp.swift', 'captureTextMenuItemTitle'],
      ['SaneClipAppDelegate+Menus.swift', 'addRecentItemsToMenu(menu)'],
      ['SaneClipAppDelegate+Menus.swift', 'buildSnippetsSubmenu()'],
      ['SaneClipAppDelegate+Menus.swift', 'SaneStandardMenu.addCoreUtilityItems'],
      ['SaneClipAppDelegate+Menus.swift', 'About / Report a Bug...']
    ],
    'history-search-filter-navigation' => [
      ['UI/History/ClipboardHistoryView.swift', 'TextField("Search clipboard history...", text: $searchText)'],
      ['UI/History/HistoryFilterBar.swift', 'Picker("Date", selection: $dateFilter)'],
      ['UI/History/HistoryFilterBar.swift', 'Picker("Type", selection: $contentTypeFilter)'],
      ['UI/History/HistoryFilterBar.swift', 'Button("Save Current")'],
      ['UI/History/HistoryListKeyboardShortcuts.swift', 'onKeyPress(.downArrow)'],
      ['UI/History/ClipboardHistoryView.swift', 'pasteSelectedItem()'],
      ['Tests/SaneClipTests.swift', 'HistoryShortcutGate.shouldHandleListShortcuts']
    ],
    'history-item-row-actions' => [
      ['UI/History/ClipboardItemRow.swift', 'contextMenu'],
      ['UI/History/ClipboardItemRow.swift', 'Button(pinMenuTitle)'],
      ['UI/History/ClipboardHistoryView.swift', 'Choose a clip, then press ⌘V to paste.'],
      ['UI/History/ClipboardItemRow.swift', 'Copy for Manual Paste (⌘V)'],
      ['UI/History/ClipboardItemRow.swift', 'Button(isPro ? "Paste as Plain Text" : lockedMenuTitle("Paste as Plain Text"))'],
      ['UI/History/ClipboardItemRow.swift', 'Button(isPro ? "Add to Paste Stack" : lockedMenuTitle("Paste Stack"))'],
      ['UI/History/ClipboardItemRow.swift', 'Button(isPro ? "Add Note..." : lockedMenuTitle("Add Note..."))'],
      ['UI/History/ClipboardItemRow.swift', 'ImageCapturePreviewSheet(item: item, clipboardManager: clipboardManager)'],
      ['UI/History/ImageCapturePreviewSheet.swift', 'Copy OCR Text'],
      ['Tests/HistoryWindowTests.swift', 'Floating keep-open keeps history visible while clearing key status'],
      ['Tests/HistoryWindowTests.swift', 'Fixed keep-open makes popover non-transient before paste and requests focus restore']
    ],
    'on-device-ai-text-actions' => [
      ['UI/History/ClipboardItemRow.swift', 'Menu("AI — On Device (macOS 26+)")'],
      ['UI/History/AITextTransformPreviewSheet.swift', 'Working entirely on this Mac…'],
      ['UI/History/AITextTransformPreviewSheet.swift', 'Button("Copy")'],
      ['UI/History/AITextTransformPreviewSheet.swift', 'Button("Cancel")'],
      ['Core/TextTransformService.swift', 'static let maximumUTF8ByteCount = 2_000'],
      ['Core/ClipboardManager.swift', 'func copyTextWithoutPaste('],
      ['project.yml', %(MARKETING_VERSION: "#{MAC_VERSION}")],
      ['Core/TextTransformService.swift', 'tools: []'],
      ['Tests/ClipboardTransformsTests.swift', 'AI preview rejects oversized clips before availability or generation'],
      ['Tests/ClipboardTransformsTests.swift', 'AI Copy writes the chosen result without changing history']
    ],
    'paste-stack-actions' => [
      ['UI/History/HistoryPasteStackPanel.swift', 'Text("Paste Stack")'],
      ['UI/History/HistoryFooterView.swift', 'clipboardManager.pasteFromStack()'],
      ['UI/History/HistoryPasteStackPanel.swift', 'clipboardManager.movePasteStackItemToTop(id: item.id)'],
      ['UI/History/HistoryPasteStackPanel.swift', 'clipboardManager.updateItemTitle(id: item.id, title: stackTitleDraft)'],
      ['UI/History/HistoryPasteStackPanel.swift', 'clipboardManager.undoLastPasteFromStack()'],
      ['UI/Settings/ClipboardSettingsView.swift', 'SaneClipSettingsCopy.pasteStackNewestFirstLabel'],
      ['Tests/HistoryColorAndStackTests.swift', 'Merge queue selection is shared state so it survives history view recreation']
    ],
    'capture-screenshot-text-actions' => [
      ['SaneClipApp.swift', 'static let captureScreenshot = Self("captureScreenshot")'],
      ['SaneClipApp.swift', 'static let captureText = Self("captureText")'],
      ['Core/Capture/CaptureWorkflow.swift', 'Capture Screenshot...'],
      ['Core/Capture/CaptureWorkflow.swift', 'Capture Text from Screen...'],
      ['Core/Capture/ScreenCaptureService.swift', 'picker.present()'],
      ['Core/Capture/ScreenCaptureService.swift', 'SCStreamOutput'],
      ['Core/Capture/ScreenCaptureService.swift', 'CMSampleBufferGetImageBuffer(sampleBuffer)'],
      ['Core/Capture/ScreenCaptureService.swift', 'nsError.code == -3801'],
      ['Core/Capture/CaptureOCRService.swift', 'VNRecognizeTextRequest'],
      ['Tests/SaneClipTests.swift', 'Capture implementation uses ScreenCaptureKit and Vision']
    ],
    'settings-general-security-history-actions' => [
      ['UI/Settings/GeneralSettingsView.swift', 'SaneLoginItemToggle()'],
      ['UI/Settings/GeneralSettingsView.swift', 'SaneDockIconToggle(showDockIcon:'],
      ['UI/Settings/GeneralSettingsView.swift', 'SaneSparkleRow('],
      ['UI/Settings/PrivacySettingsView.swift', 'SaneClipSettingsCopy.detectPasswordsLabel'],
      ['UI/Settings/PrivacySettingsView.swift', 'SaneClipSettingsCopy.touchIDLabel'],
      ['UI/Settings/PrivacySettingsView.swift', 'SaneClipSettingsCopy.encryptHistoryLabel'],
      ['UI/Settings/PrivacySettingsView.swift', 'ExcludedAppsInline('],
      ['UI/Settings/HistorySettingsView.swift', 'exportHistory()'],
      ['UI/Settings/HistorySettingsView.swift', 'importHistory()'],
      ['Tests/HistoryColorAndStackTests.swift', 'Pause capture countdown invalidates from the monitor timer, not only pasteboard changes']
    ],
    'settings-shortcuts-actions' => [
      ['UI/Settings/ShortcutsSettingsView.swift', 'KeyboardShortcuts.Recorder(for: .showClipboardHistory)'],
      ['UI/Settings/ShortcutsSettingsView.swift', 'KeyboardShortcuts.Recorder(for: .pasteAsPlainText)'],
      ['UI/Settings/ShortcutsSettingsView.swift', 'KeyboardShortcuts.Recorder(for: .pasteFromStack)'],
      ['UI/Settings/ShortcutsSettingsView.swift', 'KeyboardShortcuts.Recorder(for: .captureScreenshot)'],
      ['UI/Settings/ShortcutsSettingsView.swift', 'KeyboardShortcuts.Recorder(for: .captureText)'],
      ['UI/Settings/ShortcutsSettingsView.swift', 'Button("Reset")'],
      ['Tests/SaneClipTests.swift', 'History shortcut default uses reliable Command Shift Control Y shortcut']
    ],
    'snippets-management-actions' => [
      ['UI/Settings/SnippetsSettingsView.swift', '.accessibilityLabel("Search snippets")'],
      ['UI/Settings/SnippetsSettingsView.swift', 'Button("Paste Now")'],
      ['UI/Settings/SnippetsSettingsView.swift', 'Button("Copy for Manual Paste")'],
      ['UI/Settings/SnippetsSettingsView.swift', 'Button("Duplicate")'],
      ['UI/Settings/SnippetsSettingsView.swift', 'SnippetEditorSheet('],
      ['UI/Settings/SnippetsSettingsView.swift', 'promptValuesIfNeeded(for snippet: Snippet)'],
      ['SaneClipAppDelegate+Menus.swift', 'String(localized: "Snippets Pro") + " \u{1F512}", action: #selector(showSnippetsUpsell)']
    ],
    'storage-stats-actions' => [
      ['UI/Settings/StorageStatsView.swift', 'StatCard(title: "Total Items"'],
      ['UI/Settings/StorageStatsView.swift', 'StatCard(title: "Pinned"'],
      ['UI/Settings/StorageStatsView.swift', 'StatCard(title: "Storage"'],
      ['UI/Settings/StorageStatsView.swift', 'Items by Type'],
      ['UI/Settings/StorageStatsView.swift', 'formatBytes(_ bytes: Int64)']
    ],
    'sync-settings-actions' => [
      ['Core/Sync/SyncSettingsView.swift', '#if ENABLE_SYNC'],
      ['Core/Sync/SyncSettingsView.swift', 'CompactToggle('],
      ['Core/Sync/SyncSettingsView.swift', 'Button("Sync Now")'],
      ['Core/Sync/SyncSettingsView.swift', 'Reset iCloud Sync'],
      ['Core/Sync/SyncSettingsView.swift', 'resetSyncStatePreservingLocalHistory()'],
      ['Tests/SaneClipTests.swift', 'syncCoordinatorOffersManualReset'],
      ['Tests/SaneClipTests.swift', 'syncCoordinatorRestartDecisionAfterManualReset']
    ],
    'onboarding-permission-pro-gates' => [
      ['SaneClipApp.swift', 'WelcomeWindow.show('],
      ['SaneClipApp.swift', 'Request Accessibility Access'],
      ['SaneClipApp.swift', 'Request Screen Recording'],
      ['SaneClipApp.swift', 'AXIsProcessTrustedWithOptions(options)'],
      ['SaneClipApp.swift', 'ScreenCapturePermissionService.requestAccess()'],
      ['ProFeature.swift', 'case snippets'],
      ['Tests/SaneClipTests.swift', 'Welcome onboarding resumes on the permissions page after relaunch'],
      ['Tests/SaneClipTests.swift', 'Context menu Pro gates use lock labels instead of price labels']
    ],
    'ios-widget-extension-actions' => [
      ['iOS/SaneClipIOSApp.swift', 'SaneClip'],
      ['iOS/Views/HistoryTab.swift', 'History'],
      ['iOS/Views/PinnedTab.swift', 'Pinned'],
      ['iOS/Views/SettingsTab.swift', 'Settings'],
      ['iOSShareExtension/ShareViewController.swift', 'ShareViewController'],
      ['iOS/Intents/SaneClipShortcuts.swift', 'AppShortcutsProvider'],
      ['Tests/SecurityTests.swift', 'parseCommandExport']
    ]
  }.freeze

  IOS_ACTION = 'ios-widget-extension-actions'
  SURVEY = 'outputs/customer-ui/isolated-survey'
  SCREENSHOT_BY_ACTION = {
    'status-menu-dock-core-actions' => 'menu-status',
    'history-search-filter-navigation' => 'window-pro-search',
    'history-item-row-actions' => 'window-pro-context-menu',
    'paste-stack-actions' => 'window-pro-paste-stack',
    'capture-screenshot-text-actions' => 'settings-clipboard-760x600-bottom',
    'settings-general-security-history-actions' => 'settings-general-760x600',
    'settings-shortcuts-actions' => 'settings-shortcuts-760x600',
    'snippets-management-actions' => 'settings-snippets-760x600',
    'storage-stats-actions' => 'settings-history-760x600',
    'sync-settings-actions' => 'settings-sync-760x600',
    'onboarding-permission-pro-gates' => 'welcome-1'
  }.transform_values { |name| "#{SURVEY}/#{name}.png" }.merge(
    'on-device-ai-text-actions' => 'outputs/customer-ui/ai-proof/ai-result-preview.png'
  ).freeze

  EXTERNAL_BOUNDARIES = {
    'capture-screenshot-text-actions' => 'ScreenCaptureKit picker and Screen Recording permission require a human/system permission surface; this sweep verifies menu, shortcut, permission-copy, service, OCR, and preview fixtures only.',
    'on-device-ai-text-actions' => 'Foundation Models availability depends on macOS 26, Apple Intelligence eligibility, enablement, and model readiness; live Rewrite/Copy and Summarize/Cancel are paired with deterministic unavailable/failure/input-state tests.',
    'settings-general-security-history-actions' => 'Touch ID, selected-app panels, update checks, and import/export are verified through safe first-surface source/test guards, not destructive user-data mutation.',
    'sync-settings-actions' => 'CloudKit network completion is external; this sweep verifies the sync UI, reset confirmation, and deterministic sync coordinator tests.',
    'ios-widget-extension-actions' => 'iOS device, extension, and widget runtime are separate fixtures; this sweep verifies shipped source and tests from the Mini repo checkout.'
  }.freeze

  def initialize
    @started_at = Time.now.utc
    @run_id = @started_at.strftime('%Y%m%dT%H%M%SZ')
    @transcript = []
    @action_results = {}
    @screenshots = []
    @manifest_actions = {}
    @artifact_dir = File.join(OUTPUT_DIR, "sweep-#{@run_id}")
    @artifacts = {}
  end

  def run
    Dir.chdir(PROJECT_ROOT) do
      require_mini!
      FileUtils.mkdir_p(OUTPUT_DIR)
      FileUtils.mkdir_p(File.dirname(RECEIPT_PATH))
      ensure_manifest!
      next write_ios_receipt if @lane == 'ios'

      verify_source_and_test_guards
      verify_ai_runtime_traversal!
      collect_screenshots
      write_runtime_artifacts
      build_action_results
      verify_all_actions_have_results!
      write_receipt
      puts "Customer UI action sweep passed: #{relative(RECEIPT_PATH)}"
    end
  rescue StandardError => e
    warn "Customer UI action sweep failed: #{e.message}"
    write_failure_artifact(e)
    exit 1
  end

  private

  def require_mini!
    host = Socket.gethostname.to_s.downcase
    return if host.include?('mini')

    raise "Customer UI action sweep must run on the Mini (host=#{Socket.gethostname})"
  end

  def ensure_manifest!
    raise "Missing #{MANIFEST_PATH}" unless File.exist?(MANIFEST_PATH)

    manifest = YAML.safe_load(File.read(MANIFEST_PATH)) || {}
    @manifest_actions = Array(manifest['actions']).each_with_object({}) do |action, memo|
      id = action['id'].to_s
      memo[id] = action unless id.empty?
    end
    @lane, @store_package = self.class.lane_for(ARGV)
    unless @lane && @manifest_actions.fetch(IOS_ACTION)['platforms'] == ['ios']
      raise 'Use --macos-direct, --mac-app-store PACKAGE or --ios'
    end
    @action_ids = @lane == 'ios' ? [IOS_ACTION] : @manifest_actions.keys - [IOS_ACTION]
    puts "iOS widget and extension not tested for the #{@lane} release" unless @lane == 'ios'
    raise 'Customer UI action manifest has no actions' if @action_ids.empty?

    missing = @action_ids - ACTION_GUARDS.keys
    extra = ACTION_GUARDS.keys - @manifest_actions.keys
    raise "Sweep has no guard mapping for action(s): #{missing.join(', ')}" unless missing.empty?
    raise "Sweep has guard mapping(s) not in manifest: #{extra.join(', ')}" unless extra.empty?
  end

  def verify_source_and_test_guards
    widget = read_file('Widgets/SaneClipWidgets.swift')
    %w[RecentClipsWidget() PinnedClipsWidget()].each do |entry|
      raise "Missing Mac widget: #{entry}" unless widget.include?(entry)
    end
    manager = read_file('Core/ClipboardManager.swift')
    unless manager.include?("private func updateWidgetData() {\n        guard persistenceEnabled, !usesIsolatedStorage, !isIsolatedAIQAMode else { return }")
      raise 'Missing widget isolation guard'
    end
    ACTION_GUARDS.each do |action_id, guards|
      guards.each do |path, expected|
        content = read_file(path)
        unless content.include?(expected)
          raise "#{action_id}: missing #{expected.inspect} in #{path}"
        end
      end
      @transcript << "source_guard=#{action_id} ok checks=#{guards.length}"
    end
  end

  def self.lane_for(args)
    return ['macos-direct', nil] if args == ['--macos-direct']
    return ['ios', nil] if args == ['--ios']
    return ['mac-app-store', args.last] if args.length == 2 && args.first == '--mac-app-store'

    nil
  end

  # The iPhone release rests on what scripts/ios_release_check.sh did on simulators, never on source checks.
  def self.check_ios_proof!(proof, commit:, version:, build:, tests:, now: Time.now.to_f)
    unless proof.values_at('commit', 'version', 'build') == [commit, version, build]
      raise 'The iPhone check ran on another commit or version. Run scripts/ios_release_check.sh again'
    end
    raise 'The iPhone check is older than 12 hours' unless (0..43_200).cover?(now - proof.fetch('finished_at'))

    %w[iphone ipad].each do |name|
      device = proof.fetch('devices').fetch(name)
      unless device['exit'].zero? && device['failed'].empty? && device['skipped'].empty? && device['passed'] == tests
        raise "The iPhone check did not pass every test on #{name}"
      end
      raise "The iPhone check saved no pictures on #{name}" if device['screenshots'].empty?
    end
  end

  def write_ios_receipt
    folder = File.join(OUTPUT_DIR, 'ios-release')
    proof = JSON.parse(File.read(File.join(folder, 'latest.json')))
    commit, = Open3.capture2('git', 'rev-parse', 'HEAD')
    changes, = Open3.capture2('git', 'status', '--porcelain')
    raise 'Commit first: the iPhone check names one commit' unless changes.strip.empty?

    tests = read_file('UITests/IOSReleaseUITests.swift').scan(/func (test\w+)\(/).flatten.sort
    self.class.check_ios_proof!(proof, commit: commit.strip, version: project_version('MARKETING_VERSION'),
                                       build: project_version('CURRENT_PROJECT_VERSION'), tests: tests)
    run = relative(File.join(folder, File.basename(proof.fetch('directory'))))
    @captures = {}
    proof.fetch('devices').each do |name, device|
      device['screenshots'].each do |file, digest|
        path = File.join(run, name, File.basename(file))
        unless valid_screenshot?(path) && Digest::SHA256.file(path).hexdigest == digest
          raise "Missing or changed picture: #{path}"
        end
        @captures[path] = { 'sha256' => digest, 'captured_at' => proof.fetch('finished_at') }
      end
    end

    action = @manifest_actions.fetch(IOS_ACTION)
    proof_file = File.join(run, 'proof.json')
    ran = "#{tests.length} tests passed on a new iPhone simulator and a new iPad simulator"
    items = [evidence('mini_runtime', ran, path: proof_file),
             evidence('fixture', 'New simulators with an empty clip store', path: proof_file),
             evidence('log', 'iPhone test log', path: File.join(run, 'iphone', 'test.log')),
             evidence('log', 'iPad test log', path: File.join(run, 'ipad', 'test.log'))]
    items += @captures.keys.map { |path| evidence('screenshot', File.basename(path, '.png'), path: path) }
    report = customer_ui_contract_report_before_receipt
    receipt = {
      app: APP_NAME, status: 'passed', host: Socket.gethostname, generated_at: @started_at.iso8601,
      manifest_sha256: report.fetch('manifest_sha256'), source_fingerprint: report.fetch('source_fingerprint'),
      lane: @lane, commit: proof.fetch('commit'), tested_action_ids: [IOS_ACTION], captures: @captures, screenshots: @captures.keys,
      not_tested: ['iCloud sync between two devices', 'A physical iPhone or iPad', 'Setapp on iPhone'],
      action_results: {
        IOS_ACTION => {
          coverage_status: 'covered', completion_scope: 'live_runtime_traversal', proof_level: action.fetch('required_proof_level'),
          functional_state: { status: 'established', detail: functional_state_detail(action) },
          declared_inputs: Array(action['user_inputs']), covered_assertions: Array(action['expected_outputs']),
          workflow: { runner: 'scripts/ios_release_check.sh', outcome: ran, completion_scope: 'live_runtime_traversal',
                      steps_covered: Array(action['steps']), artifacts: [proof_file] },
          evidence: items
        }
      }
    }
    [RECEIPT_PATH, MIRROR_RECEIPT_PATH].each { |path| File.write(path, JSON.pretty_generate(receipt) + "\n") }
    puts "iPhone and iPad check passed: #{relative(RECEIPT_PATH)}"
  end

  # The surveyed copy is re-signed so it can run here. Its code must match the App Store package exactly.
  def self.check_same_code!(surveyed, packaged)
    digests = Dir.mktmpdir do |dir|
      [surveyed, packaged].each_with_index.map do |source, index|
        copy = File.join(dir, index.to_s)
        FileUtils.cp(source, copy)
        _, status = Open3.capture2e('/usr/bin/codesign', '--remove-signature', copy)
        raise "Could not read the code in #{source}" unless status.success?

        Digest::SHA256.file(copy).hexdigest
      end
    end
    raise 'The surveyed app is not the code in the App Store package' unless digests.uniq.one?

    digests.first
  end

  def verify_store_package!(surveyed)
    Dir.mktmpdir do |dir|
      expanded = File.join(dir, 'package')
      _, status = Open3.capture2e('/usr/sbin/pkgutil', '--expand-full', @store_package, expanded)
      raise "Could not open the App Store package: #{@store_package}" unless status.success?

      packaged = Dir.glob("#{expanded}/*.pkg/Payload/#{APP_NAME}.app/Contents/MacOS/#{APP_NAME}")
      raise 'The App Store package must hold one app' unless packaged.one?

      @store_evidence = { package_sha256: Digest::SHA256.file(@store_package).hexdigest,
                          unsigned_code_sha256: self.class.check_same_code!(surveyed, packaged.first) }
      @transcript << "app_store_package=#{@store_evidence[:package_sha256]} same_code=true"
    end
  end

  def self.check_capture!(record, digest, executable_sha, now: Time.now.to_f)
    unless record.fetch('executable_sha256') == executable_sha && record.fetch('sha256') == digest &&
           (0..43_200).cover?(now - record.fetch('captured_at'))
      raise 'Screenshot is stale, modified or from a different executable'
    end
  end

  def collect_screenshots
    ai = JSON.parse(File.read(AI_RUNTIME_TRAVERSAL_PATH))
    @executable_sha = ai.fetch('installed_executable_sha256')
    @captures = {}
    @screenshots = @action_ids.map do |id|
      path = screenshot_for(id)
      raise "Missing or invalid screenshot: #{path}" unless valid_screenshot?(path) && !File.symlink?(path)
      record = if id == 'on-device-ai-text-actions'
                 raise 'Unexpected AI picture' unless ai.fetch('screenshot') == path
                 { 'sha256' => ai.fetch('screenshot_sha256'), 'executable_sha256' => @executable_sha,
                   'captured_at' => Time.iso8601(ai.fetch('generated_at')).to_f }
               else
                 sidecar = path.delete_suffix('.png') + '.json'
                 raise 'Linked capture metadata' if File.symlink?(sidecar)
                 JSON.parse(File.read(sidecar))
               end
      self.class.check_capture!(record, Digest::SHA256.file(path).hexdigest, @executable_sha)
      @captures[path] = record
      path
    end
    @transcript << "screenshot_fixtures=#{@screenshots.join(', ')}"
  end

  def verify_ai_runtime_traversal!
    raise "Missing live AI traversal receipt: #{AI_RUNTIME_TRAVERSAL_PATH}" unless File.file?(AI_RUNTIME_TRAVERSAL_PATH)

    receipt = JSON.parse(File.read(AI_RUNTIME_TRAVERSAL_PATH))
    required_truths = [
      receipt.dig('rewrite', 'menu_visible'),
      receipt.dig('rewrite', 'loading_observed'),
      receipt.dig('rewrite', 'result_observed'),
      receipt.dig('rewrite', 'copy_clicked'),
      receipt.dig('rewrite', 'pasteboard_matches_result'),
      receipt.dig('rewrite', 'original_history_unchanged'),
      receipt.dig('summarize', 'cancel_clicked'),
      receipt['running_saneclip_processes'] == 1,
      receipt.dig('rewrite', 'generated_history_rows_after_copy') == 0
    ]
    raise 'Live AI traversal receipt is incomplete' unless required_truths.all?
    sensitive_keys = %w[fixture result pasteboard source_text generated_text pasteboard_after_copy result_observed_text]
    serialized_keys = JSON.generate(receipt).downcase
    if sensitive_keys.any? { |key| serialized_keys.include?("\"#{key}\"") }
      raise 'Live AI traversal receipt must not persist prompt, result, or pasteboard text'
    end
    raise 'Live AI traversal version mismatch' unless receipt['version'] == project_version('MARKETING_VERSION')
    raise 'Live AI traversal build mismatch' unless receipt['build'] == project_version('CURRENT_PROJECT_VERSION')
    raise 'Live AI traversal source mismatch' unless receipt['source_sha256'] == ai_runtime_source_digest
    executable = File.join(receipt.fetch('installed_app'), 'Contents', 'MacOS', APP_NAME)
    raise 'Live AI traversal installed executable is missing' unless File.file?(executable)
    executable_digest = Digest::SHA256.file(executable).hexdigest
    unless executable_digest == receipt.fetch('installed_executable_sha256')
      raise 'Live AI traversal installed executable digest mismatch'
    end
    verify_store_package!(executable) if @store_package

    screenshot = File.join(PROJECT_ROOT, receipt.fetch('screenshot'))
    raise 'Live AI traversal screenshot is missing' unless valid_screenshot?(screenshot)
    digest = Digest::SHA256.file(screenshot).hexdigest
    raise 'Live AI traversal screenshot digest mismatch' unless digest == receipt.fetch('screenshot_sha256')

    generated_at = Time.iso8601(receipt.fetch('generated_at'))
    receipt_age = Time.now.utc - generated_at
    raise 'Live AI traversal receipt timestamp is in the future' if receipt_age < -300
    raise 'Live AI traversal receipt is older than 24 hours' if receipt_age > 86_400

    @artifacts[:ai_runtime_traversal] = relative(AI_RUNTIME_TRAVERSAL_PATH)
    @transcript << "live_ai_traversal=#{@artifacts[:ai_runtime_traversal]} ok"
  end

  def ai_runtime_source_digest
    guards = ACTION_GUARDS.fetch('on-device-ai-text-actions')
    payload = guards.map { |path, _expected| "#{path}\n#{read_file(path)}" }.join("\n")
    Digest::SHA256.hexdigest(payload)
  end

  def write_runtime_artifacts
    FileUtils.mkdir_p(@artifact_dir)

    @artifacts[:mini_runtime] = write_json_artifact(
      'mini-runtime-evidence.json',
      generated_at: @started_at.iso8601,
      host: Socket.gethostname,
      app: APP_NAME,
      runner: relative(__FILE__),
      proof_type: 'mixed_source_and_runtime',
      note: 'Mini source guards plus observed screenshot digests. Live Rewrite/Copy and Summarize/Cancel are in runtime-traversal.json. Other actions are structured coverage, not live click completion.',
      live_ai_traversal: relative(AI_RUNTIME_TRAVERSAL_PATH),
      running_saneclip_processes: `pgrep -x SaneClip`.to_s.lines.map(&:strip).reject(&:empty?).length,
      actions: @action_ids.map do |action_id|
        action = @manifest_actions.fetch(action_id)
        shot = screenshot_for(action_id)
        shot_abs = File.join(PROJECT_ROOT, shot)
        {
          id: action_id,
          surfaces: Array(action['surfaces']),
          inputs: Array(action['user_inputs']),
          expected_outputs: Array(action['expected_outputs']),
          screenshot: shot,
          observed_screenshot_sha256: Digest::SHA256.file(shot_abs).hexdigest,
          observed_screenshot_bytes: File.size(shot_abs),
          source_guards_verified: ACTION_GUARDS.fetch(action_id).length,
          completion_scope: action_completion_scope(action_id)
        }
      end
    )

    @artifacts[:fixture] = write_json_artifact(
      'fixture-state.json',
      generated_at: @started_at.iso8601,
      fixture_root: 'Tests/Fixtures/customer-ui/clipboard-history/',
      state: 'established',
      representative_items: ['text', 'url', 'code', 'image', 'snippet', 'collection', 'tag', 'paste_stack'],
      proof_files: @screenshots
    )

    @artifacts[:state_receipt] = write_json_artifact(
      'settings-state-receipt.json',
      generated_at: @started_at.iso8601,
      app_version: project_version('MARKETING_VERSION'),
      app_build: project_version('CURRENT_PROJECT_VERSION'),
      verified_surfaces: @action_ids,
      external_boundaries: EXTERNAL_BOUNDARIES
    )

    @artifacts[:runtime_log] = write_text_artifact(
      'customer-action-runtime.log',
      [
        "Generated: #{@started_at.iso8601}",
        "Version: #{project_version('MARKETING_VERSION')} (#{project_version('CURRENT_PROJECT_VERSION')})",
        "Actions: #{@action_ids.join(', ')}",
        "Screenshots: #{@screenshots.join(', ')}",
        "External boundaries: #{EXTERNAL_BOUNDARIES}"
      ].join("\n")
    )
  end

  def build_action_results
    @action_ids.each do |action_id|
      action = @manifest_actions.fetch(action_id)
      evidence_items = action_evidence(action_id, action)
      if EXTERNAL_BOUNDARIES.key?(action_id)
        evidence_items << evidence('external_boundary', EXTERNAL_BOUNDARIES.fetch(action_id))
      end
      @action_results[action_id] = {
        coverage_status: 'covered',
        completion_scope: action_completion_scope(action_id),
        proof_level: action.fetch('required_proof_level'),
        functional_state: {
          status: 'established',
          detail: functional_state_detail(action)
        },
        declared_inputs: Array(action['user_inputs']),
        covered_assertions: Array(action['expected_outputs']),
        workflow: workflow_proof(action_id, action, evidence_items),
        evidence: evidence_items
      }
    end
  end

  def write_receipt
    report = customer_ui_contract_report_before_receipt
    receipt = {
      app: APP_NAME,
      status: 'passed',
      host: Socket.gethostname,
      generated_at: @started_at.iso8601,
      manifest_sha256: report.fetch('manifest_sha256'),
      source_fingerprint: report.fetch('source_fingerprint'),
      lane: @lane,
      app_store_package: @store_evidence,
      not_tested: [IOS_ACTION],
      mac_widget: {
        source_checks: 'Recent and pinned widget source checked. Isolated QA does not update the shared store.',
        display: 'Not tested on screen',
        packaging: @store_package ? 'Checked separately by the App Store package check' : 'Checked separately by the final ZIP gate before publication'
      },
      executable_sha256: @executable_sha,
      captures: @captures,
      tested_action_ids: @action_ids,
      action_results: @action_results,
      screenshots: @screenshots.map { |path| relative(File.join(PROJECT_ROOT, path)) },
      evidence: {
        app_version: project_version('MARKETING_VERSION'),
        app_build: project_version('CURRENT_PROJECT_VERSION'),
        sweep_started_at: @started_at.iso8601,
        sweep_mode: 'Mini structured customer-surface coverage with explicit external-boundary scoping; no destructive user-data mutation and no fake live click proof.',
        transcript: @transcript,
        artifacts: @artifacts,
        external_boundaries: EXTERNAL_BOUNDARIES.except(IOS_ACTION)
      }
    }

    FileUtils.mkdir_p(File.dirname(RECEIPT_PATH))
    File.write(RECEIPT_PATH, JSON.pretty_generate(receipt) + "\n")
    File.write(MIRROR_RECEIPT_PATH, JSON.pretty_generate(receipt) + "\n")
    puts "Transcript: #{@artifacts[:runtime_log]}"
  end

  def customer_ui_contract_report_before_receipt
    FileUtils.rm_f(RECEIPT_PATH)
    FileUtils.rm_f(MIRROR_RECEIPT_PATH)
    out, status = Open3.capture2e(SANEMASTER, 'customer_ui_contract', '--json', '--no-exit')
    raise "customer_ui_contract failed before receipt write: #{out}" unless status.success?

    # SaneMaster emits a workflow receipt before JSON command output. Parse the
    # JSON document rather than assuming its first byte is the opening brace.
    json = out.lines.drop_while { |line| line.lstrip !~ /\A\{/ }.join
    raise "customer_ui_contract returned no JSON report: #{out}" if json.empty?

    JSON.parse(json)
  end

  def verify_all_actions_have_results!
    missing = @action_ids - @action_results.keys
    raise "Missing per-action QA result(s): #{missing.join(', ')}" unless missing.empty?

    extra = @action_results.keys - @action_ids
    raise "Per-action QA result(s) not in manifest: #{extra.join(', ')}" unless extra.empty?
  end

  def action_evidence(action_id, action)
    evidence_items = [
      evidence('source_guard', "#{ACTION_GUARDS.fetch(action_id).length} shipped source/test markers verified on the Mini")
    ]

    Array(action['required_evidence_types']).each do |type|
      case type.to_s
      when 'mini_runtime'
        evidence_items << evidence('mini_runtime', "Mini runtime metadata for #{action_id}", path: @artifacts.fetch(:mini_runtime))
      when 'mini_click'
        if action_id == 'on-device-ai-text-actions'
          evidence_items << evidence(
            'mini_click',
            'Live Mini Rewrite/Copy and Summarize/Cancel traversal',
            path: @artifacts.fetch(:ai_runtime_traversal)
          )
        else
          raise "#{action_id}: mini_click evidence requires real UI automation and is not produced by this sweep"
        end
      when 'screenshot'
        evidence_items << evidence('screenshot', "Mini visual proof for #{action_id}", path: screenshot_for(action_id))
      when 'fixture'
        evidence_items << evidence('fixture', "Established representative clipboard fixture state for #{action_id}", path: @artifacts.fetch(:fixture))
      when 'state_receipt'
        evidence_items << evidence('state_receipt', "State receipt for #{action_id}", path: @artifacts.fetch(:state_receipt))
      when 'log'
        evidence_items << evidence('log', "Runtime log for #{action_id}", path: @artifacts.fetch(:runtime_log))
      else
        evidence_items << evidence(type.to_s, "Required evidence type #{type} recorded for #{action_id}")
      end
    end

    needs_screenshot = action['required_proof_level'].to_s == 'runtime_visual' ||
                       Array(action['evidence']).any? { |item| item.to_s.downcase.include?('screenshot') }
    if needs_screenshot && Array(action['required_evidence_types']).none? { |type| type.to_s == 'screenshot' }
      evidence_items << evidence('screenshot', "Mini visual proof for #{action_id}", path: screenshot_for(action_id))
    end

    evidence_items
  end

  def workflow_proof(action_id, action, evidence_items)
    live = action_completion_scope(action_id) == 'live_runtime_traversal'
    {
      runner: relative(__FILE__),
      outcome: if live
                 "#{action['title']} covered by live Mini interaction plus deterministic state tests"
               else
                 "#{action['title']} covered by structured Mini source, visual, fixture, and runtime evidence; not live click/paste completion proof"
               end,
      completion_scope: action_completion_scope(action_id),
      steps_covered: Array(action['steps']),
      artifacts: evidence_items.map { |item| item[:path] }.compact
    }
  end

  def action_completion_scope(action_id)
    action_id == 'on-device-ai-text-actions' ? 'live_runtime_traversal' : 'structured_coverage_only'
  end

  def functional_state_detail(action)
    state = action['functional_state'] || {}
    [state['description'], Array(state['setup_steps']).join(' '), Array(state['fixture_paths']).join(', ')]
      .compact
      .reject(&:empty?)
      .join(' ')
  end

  def evidence(type, detail, path: nil)
    detail = detail.to_s.strip
    raise "Blank evidence detail for #{type}" if detail.empty?

    item = { type: type, detail: detail }
    item[:path] = path if path
    item[:sha256] = @captures.fetch(path).fetch('sha256') if type == 'screenshot'
    item
  end

  def screenshot_for(action_id)
    SCREENSHOT_BY_ACTION.fetch(action_id)
  end

  def read_file(path)
    full_path = File.join(PROJECT_ROOT, path)
    raise "Source guard file missing: #{path}" unless File.exist?(full_path)

    File.read(full_path)
  end

  def project_version(key)
    source = File.exist?('project.yml') ? File.read('project.yml') : ''
    match = source.match(/#{Regexp.escape(key)}:\s*(.+)$/)
    match ? match[1].strip.delete('"') : 'unknown'
  end

  def valid_screenshot?(path)
    return false unless File.size?(path)

    out, status = Open3.capture2e('sips', '-g', 'pixelWidth', '-g', 'pixelHeight', path)
    return false unless status.success?

    width = out[/pixelWidth:\s*(\d+)/, 1].to_i
    height = out[/pixelHeight:\s*(\d+)/, 1].to_i
    width >= 80 && height >= 80
  end

  def write_json_artifact(name, payload)
    write_text_artifact(name, "#{JSON.pretty_generate(payload)}\n")
  end

  def write_text_artifact(name, content)
    FileUtils.mkdir_p(@artifact_dir)
    path = File.join(@artifact_dir, name)
    File.write(path, content)
    relative(path)
  end

  def relative(path)
    path.to_s.start_with?(PROJECT_ROOT) ? path.to_s.delete_prefix("#{PROJECT_ROOT}/") : path.to_s
  end

  def write_failure_artifact(error)
    FileUtils.mkdir_p(OUTPUT_DIR)
    path = File.join(OUTPUT_DIR, "customer-ui-action-sweep-failed-#{@started_at.strftime('%Y%m%dT%H%M%SZ')}.txt")
    File.write(path, ([@transcript, "#{error.class}: #{error.message}", *error.backtrace].flatten.join("\n") + "\n"))
    warn "Failure transcript: #{relative(path)}"
  rescue StandardError
    nil
  end
end

CustomerUIActionSweep.new.run if __FILE__ == $PROGRAM_NAME
