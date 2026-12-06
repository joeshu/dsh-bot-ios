import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

const root = path.resolve(import.meta.dirname, '..', '..');
const read = (rel) => fs.readFileSync(path.join(root, rel), 'utf8');

test('P1 & Message Footers: ChatView avoids corner-clipping non-bubble assistant text and uses UserMessageFooterBar', () => {
  const chatView = read('ios/Sources/UI/ChatView.swift');
  assert.match(
    chatView,
    /\.clipShape\(RoundedRectangle\(cornerRadius:\s*host\.useBubbleLayout\s*&&\s*isUser\s*\?\s*DS\.Radius\.lg\s*:\s*0/,
    'non-bubble assistant text must not be clipped by RoundedRectangle(cornerRadius: DS.Radius.lg)'
  );
  assert.doesNotMatch(chatView, /Text\("你"\)/, 'redundant user header above user bubble should be removed');
  assert.match(chatView, /UserMessageFooterBar\(/, 'user bubbles must render bottom right-aligned UserMessageFooterBar');
  assert.match(chatView, /turnTelemetry:\s*msg\.id == sessionMessages\.last\?\.id/, 'latest assistant footer should pass turnTelemetry');
  assert.match(chatView, /\.overlay\(alignment:\s*\.bottom\)\s*\{\s*jumpToLatestRow\(proxy:\s*proxy\)\s*\}/, 'jumpToLatestRow must be centered like Web toBottomSlot');
});

test('P2: Top nav bar is constrained to single <=44pt row and trajectory badge does not overlap icon', () => {
  const header = read('ios/Sources/UI/ChatCockpitHeaderView.swift');
  assert.match(header, /\.frame\(height:\s*DS\.Space\.minTap\)/, 'sessionNavigationHeader must be strictly constrained to 44pt');
  assert.doesNotMatch(header, /permissionModeLabel/, 'model/permission subtitle must not overflow inside .principal');

  const chatView = read('ios/Sources/UI/ChatView.swift');
  const trajectoryIdx = chatView.indexOf('Image(systemName: "list.bullet.indent")');
  assert.ok(trajectoryIdx > 0);
  const trajectorySlice = chatView.slice(trajectoryIdx - 120, trajectoryIdx + 320);
  assert.doesNotMatch(trajectorySlice, /ZStack\(alignment:\s*\.topTrailing\)/, 'trajectory count badge must not overlap list.bullet.indent via ZStack');
  assert.match(trajectorySlice, /HStack\(spacing:\s*3\)/, 'trajectory icon and count pill should sit side by side');
});

test('P3: Parallel tool burst card uses non-truncating title and compact ChatTimelineProcessTool rows', () => {
  const cards = read('ios/Sources/UI/ChatCardsAndSheets.swift');
  assert.match(cards, /if isExpanded \{ return "\\\(activities\.count\) 项工具操作 · 点击收起" \}/);
  assert.match(cards, /ChatTimelineProcessTool\(/, 'expanded burst card must reuse compact ChatTimelineProcessTool');
  const expandedIdx = cards.indexOf('if isExpanded {');
  const expandedBlock = cards.slice(expandedIdx, expandedIdx + 700);
  assert.doesNotMatch(expandedBlock, /DSHToolActivityCard\(/, 'legacy bloated DSHToolActivityCard must not be used in expanded burst card');
});

test('P4 & P5: Tool header pins trailingStatus without ViewThatFits wrap; thinking header aligns cleanly with live timer', () => {
  const timeline = read('ios/Sources/UI/ChatTimelineComponents.swift');
  const headerIdx = timeline.indexOf('private func headerRow(intent:');
  const headerBlock = timeline.slice(headerIdx, headerIdx + 900);
  assert.doesNotMatch(headerBlock, /ViewThatFits\(in:\s*\.horizontal\)/, 'headerRow must not fall back to left-aligned VStack orphaning chevron');
  assert.match(headerBlock, /trailingStatus[\s\S]*\.layoutPriority\(1\)/, 'trailingStatus must stay pinned right with layoutPriority(1)');

  assert.match(timeline, /var startedAt: Date\? = nil/, 'ChatThinkingDisclosure must support live startedAt timer');
  assert.match(timeline, /ToolElapsedLabel\(startedAt:\s*startedAt\)/, 'streaming thinking must render live elapsed seconds');

  const streaming = read('ios/Sources/UI/ChatStreamingViews.swift');
  assert.match(streaming, /startedAt:\s*liveStream\.startedAt/, 'streaming segment must pass startedAt to ChatThinkingDisclosure');
});

test('P6 & Web Composer Parity: 28pt uniform controls, real model name, collapsible QueueDock, and external .dock ContextMeter', () => {
  const composer = read('ios/Sources/UI/ChatComposerBarView.swift');
  assert.match(composer, /ToolIntentPresenter\.shortModelName\(modelName\)/, 'composerModelButton must display actual model short name');
  assert.match(composer, /private var composerPermissionButton: some View/, 'permission mode control must live in composer control row');
  assert.match(composer, /let showRows = queuedRows\.count == 1 \|\| queueExpanded/, 'QueueDock must collapse when 2+ items are queued');
  assert.match(composer, /计划模式：描述目标，模型将先给出方案…/, 'Plan mode should swap composer placeholder instead of adding a top banner');

  const hstackIdx = composer.indexOf('HStack(spacing: 2) {');
  const dockIdx = composer.indexOf('ChatSessionMetricsButton(');
  assert.ok(hstackIdx > 0 && dockIdx > hstackIdx);
  const cardEndIdx = composer.indexOf('.dsElevation(composerFocused ? .floating : .card)');
  assert.ok(dockIdx > cardEndIdx, 'ChatSessionMetricsButton must be placed outside and below the composer card (.dock)');

  const streaming = read('ios/Sources/UI/ChatStreamingViews.swift');
  assert.match(streaming, /streamMetrics\.bytesPerSecond >= 51/, 'low byte rates (<51 B/s) must not format as misleading 0.0 KiB/s');
  assert.match(streaming, /Circle\(\)\s*\.trim\(from:\s*0/, 'below-composer .dock must render ContextMeter ring gauge');
});

test('Scroll stability: initialChatAnchor preserves a single structural ScrollView identity across swipe/follow changes', () => {
  const chatView = read('ios/Sources/UI/ChatView.swift');
  const start = chatView.indexOf('func initialChatAnchor(');
  assert.ok(start > 0);
  const block = chatView.slice(start, start + 650);
  assert.doesNotMatch(block, /if #available\(iOS 18\.0, \*\),\s*!searching/, 'must not branch @ViewBuilder on dynamic searching state');
  assert.doesNotMatch(block, /if followingLive\s*\{/, 'must not branch @ViewBuilder on dynamic followingLive state');
  assert.match(block, /defaultScrollAnchor\(searching \? nil : \.bottom, for: \.initialOffset\)/);
  assert.match(block, /defaultScrollAnchor\(followingLive \? \.bottom : nil, for: \.sizeChanges\)/);
});

test('Streaming performance & anti-jitter: no double-render lastProgressDate, non-animated tail-scroll, decoupled telemetry, and bounded live markdown', () => {
  const streaming = read('ios/Sources/UI/ChatStreamingViews.swift');
  assert.doesNotMatch(streaming, /@State private var lastProgressDate/, 'StreamingTurnRow must not mutate @State lastProgressDate on every delta');
  assert.doesNotMatch(streaming, /\.animation\(reduceMotion \? nil : DS\.Motion\.micro, value: liveStream\.phase\)/, 'provisionalTimeline must not implicitly animate whole VStack on phase transitions');
  assert.match(streaming, /if !isComplete && raw\.utf8\.count > 1024/, 'long live tails must bypass per-token AttributedString(markdown:) parsing');

  const scroll = read('ios/Sources/UI/ChatScrollAnchorController.swift');
  assert.match(scroll, /if streaming, let distance = bottomDistance, distance <= 4 \{ return \}/, 'streaming tail-scroll must skip redundant scrollTo when already pinned at bottom');
  assert.match(scroll, /transaction\.animation = nil[\s\S]*?proxy\.scrollTo\("chat_bottom", anchor: \.bottom\)/, 'streaming tail-scroll must execute without animation to prevent jitter');

  const models = read('ios/Sources/Runtime/AgentModels.swift');
  assert.match(models, /public private\(set\) var lastProgressDate: Date = Date\(\)/);
  assert.match(models, /public var elapsedSeconds: Int = 0\n/, 'elapsedSeconds must not call willMutateState() on StreamingTurnState');
});

test('Tool expansion performance: no global @ObservedObject ChatPresentationState broadcast storm and single intent parse per render', () => {
  const pres = read('ios/Sources/UI/ChatPresentationState.swift');
  assert.doesNotMatch(pres, /@Published private var expansion/, 'ChatPresentationState.expansion must not broadcast @Published changes to every row');

  const timeline = read('ios/Sources/UI/ChatTimelineComponents.swift');
  assert.doesNotMatch(timeline, /@ObservedObject private var presentation = ChatPresentationState\.shared/, 'tool and thinking rows must not globally subscribe to ChatPresentationState.shared');
  assert.match(timeline, /private func headerRow\(intent: ToolIntentPresenter\.IntentPresentation\)/, 'ChatTimelineProcessTool must reuse a single ToolIntentPresenter.present(activity) result per render');
  assert.match(timeline, /ToolIntentExplanation\(activity: activity, precomputedIntent: intent\)/);
});
