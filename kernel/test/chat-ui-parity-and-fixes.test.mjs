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

test('End-to-end streaming audit: 30Hz host isolation, zero-jump markdown parity, LiveMetrics phase, and live top telemetry pill', () => {
  const host = read('ios/Sources/Runtime/LocalAgentHost.swift');
  const deltaIdx = host.indexOf('case "chat.delta":');
  assert.ok(deltaIdx > 0);
  const deltaBlock = host.slice(deltaIdx, deltaIdx + 900);
  assert.match(
    deltaBlock,
    /if self\.unconfirmedSubmissionSessions\.contains\(sessionId\)\s*\{\s*self\.unconfirmedSubmissionSessions\.remove\(sessionId\)\s*\}/,
    'chat.delta must guard unconfirmedSubmissionSessions.remove to prevent 30Hz LocalAgentHost.objectWillChange broadcast storm'
  );

  const models = read('ios/Sources/Runtime/AgentModels.swift');
  assert.match(models, /@Published public var phase: StreamTurnPhase = \.connecting/, 'LiveMetrics must publish stream phase');
  assert.match(models, /if liveMetrics\.phase != phase \{ liveMetrics\.phase = phase \}/);

  const streaming = read('ios/Sources/UI/ChatStreamingViews.swift');
  assert.match(streaming, /private struct StableMarkdownBlocksView: View, Equatable/);
  assert.match(streaming, /DSMarkdownText\(block, compactSpacing: false\)\.equatable\(\)/, 'streaming stable blocks must match settled spacing to prevent double layout jump');
  assert.match(streaming, /Text\("▏"\)\.foregroundColor\(phaseAccent\.opacity\(0\.85\)\)/, 'cursor must not include a leading space that wraps onto an empty line');
  assert.doesNotMatch(streaming, /Text\(" ▎"\)/);

  const timeline = read('ios/Sources/UI/ChatTimelineComponents.swift');
  assert.match(timeline, /private static func utf8Suffix\(_ text: String, maxBytes: Int\)/, 'ultra-long thinking must slice by O(1) UTF-8 bytes');

  const chatView = read('ios/Sources/UI/ChatView.swift');
  assert.match(chatView, /if topPill == \.telemetry[\s\S]*?LiveChatMetricsRow\(stream: stream\)/, 'top telemetry pill must observe liveMetrics via LiveChatMetricsRow');
});

test('Round 2 deep streaming optimization: row inset parity, incremental liveTail, live syntax highlighting, 3-zone scroll quantizer, and O(1) projection', () => {
  const streaming = read('ios/Sources/UI/ChatStreamingViews.swift');
  assert.match(streaming, /\(lhs\.isComplete \|\| lhs\.phaseAccent == rhs\.phaseAccent\)/, 'sealed StreamingTextSegmentCard must not re-render when phaseAccent changes');
  assert.match(streaming, /\.frame\(maxWidth: \.infinity, alignment: \.leading\)\s*\.padding\(\.horizontal, 8\)\s*\.padding\(\.vertical, 2\)\s*\.onChange\(of: liveStream\.contentByteCount\)/, 'StreamingTurnRow outer insets must match settled messageRow pixel-for-pixel');
  assert.match(streaming, /DSMarkdownText\.highlightedLiveCode\(/, 'live code card must reuse DSMarkdownText shared syntax highlighting');
  assert.match(streaming, /Text\(verbatim: code\.body\)/, 'private and ultra-long live code blocks must retain verbatim fallback');
  assert.match(streaming, /stabilizeUnclosedInlineMarkdown\(/, 'live inline markdown must close trailing unclosed markers to avoid flicker');

  const design = read('ios/Sources/UI/DesignSystem.swift');
  assert.match(design, /private final class DSCodeLineHighlightCache/, 'DesignSystem must cache highlighted code lines across live and settled views');
  assert.match(design, /static func highlightedLiveCode\(/);
  assert.match(design, /static func mayContainInlineMarkdown\(/);

  const models = read('ios/Sources/Runtime/AgentModels.swift');
  assert.match(models, /private\(set\) var liveTail = ""/, 'SegmentMarkdownParser must maintain incremental liveTail without per-delta concatenation');
  assert.doesNotMatch(models, /var liveTail: String \{\s*if completedLines\.isEmpty/);

  const presentation = read('ios/Sources/Runtime/StreamingMarkdownPresentation.swift');
  assert.match(presentation, /let startLine: Int/, 'truncated live code tail must preserve rolling startLine numbers');

  const chatView = read('ios/Sources/UI/ChatView.swift');
  assert.match(chatView, /let crossedPinned = \(old <= 4\) != \(next <= 4\)/, 'ChatBottomDistance quantizer must track exact <= 4 pin boundary');
  assert.match(chatView, /let crossedAway = \(old < 36\) != \(next < 36\)/, 'ChatBottomDistance quantizer must track exact < 36 jump-pill boundary');
  assert.match(chatView, /StreamPhaseIndicatorDot\(streamMetrics: stream\.liveMetrics\)/);

  const ordering = read('ios/Sources/UI/ChatTimelineOrdering.swift');
  assert.match(ordering, /previous\.snapshot\.sessionActivities == sessionActivities/, 'ChatTranscriptProjection must short-circuit when only unrelated background sessions mutate');
  assert.match(ordering, /DSChatControlText\.hasVisibleAssistantContent\(item\.content\)/);

  const host = read('ios/Sources/Runtime/LocalAgentHost.swift');
  assert.match(host, /private static func isChronologicallyOrdered\(/, 'upsertChronologicalMessage must use O(1) tail fast path before falling back to sortSessionMessages');
});

test('IMG_1222/1223 real-device audit: 32K reasoning token budget, chronological continuation badge, smart burst subtitle, compact tool alignment, and auto-dismiss toast', () => {
  const entry = read('kernel/runtime/dsh-ios-entry.mjs');
  assert.match(entry, /maxTokens:\s*isFlagship \? 32768 : 16384/, 'custom reasoning/flagship models must get 32768 output token budget to avoid 61k-char reasoning cutoffs');

  const chatView = read('ios/Sources/UI/ChatView.swift');
  const thinkingIdx = chatView.indexOf('ChatThinkingDisclosure(content: msg.reasoning');
  const contIdx = chatView.indexOf('if needsContinuation {');
  assert.ok(thinkingIdx > 0 && contIdx > thinkingIdx, 'needsContinuation badge must render below ChatThinkingDisclosure, not above it');
  assert.match(chatView, /\.task\(id: actionStatus\)/, 'transient actionStatus banners must auto-dismiss');

  const cards = read('ios/Sources/UI/ChatCardsAndSheets.swift');
  assert.match(cards, /private var compactBurstSubtitle: String\?/, 'DSHToolBurstCard must replace generic placeholder subtitle with failed snippet or tool breakdown');

  const timeline = read('ios/Sources/UI/ChatTimelineComponents.swift');
  const compactIdx = timeline.indexOf('struct ChatTimelineCompactTool: View {');
  const compactSlice = timeline.slice(compactIdx, compactIdx + 1200);
  assert.doesNotMatch(compactSlice, /ViewThatFits\(in:\s*\.horizontal\)/, 'ChatTimelineCompactTool must not break trailing status onto a misaligned second line on standard widths');

  const ordering = read('ios/Sources/UI/ChatTimelineOrdering.swift');
  assert.match(ordering, /case \.tool, \.toolBurst:\s*lastAnswerID = nil/, 'ReplyChrome must not attach final-reply footer to intermediate pre-tool narrations');
});


