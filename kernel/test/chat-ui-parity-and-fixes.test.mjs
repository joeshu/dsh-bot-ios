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
  assert.match(chatView, /conversationScrollRegion\(proxy: proxy, timeline: timeline\)\s*\.safeAreaInset\(edge: \.bottom, spacing: 0\)\s*\{\s*VStack\(spacing: 0\)\s*\{\s*conversationFooterNotices/,
    'latest navigation must not reserve a separate row in the reading viewport');
  assert.match(chatView, /composerBar\([\s\S]*?jumpTitle: jumpTitle,[\s\S]*?onJumpToLatest:/,
    'latest navigation belongs in the existing metrics row below the composer');
});

test('P2: Top nav bar is constrained to single <=44pt row and trajectory stays in the menu and bottom navigator', () => {
  const header = read('ios/Sources/UI/ChatCockpitHeaderView.swift');
  assert.match(header, /\.frame\(height:\s*DS\.Space\.minTap\)/, 'sessionNavigationHeader must be strictly constrained to 44pt');
  assert.doesNotMatch(header, /permissionModeLabel/, 'model/permission subtitle must not overflow inside .principal');

  const chatView = read('ios/Sources/UI/ChatView.swift');
  assert.doesNotMatch(chatView, /stepBadgeCount|Image\(systemName: "list.bullet.indent"\)/)
  assert.match(chatView, /toolRecordNavigator\(owner:[\s\S]*onOpenTrajectory: \{ trajectoryShowsTools = true; showsTrajectory = true \}/)
  assert.match(read('ios/Sources/UI/ChatSessionMenu.swift'), /任务与进度", "checklist", \[[^\]]*\.trace/)
  assert.doesNotMatch(read('ios/Sources/UI/ChatSessionReadModel.swift'), /sessionActivityCount|host\.objectWillChange/)
});

test('P3: Parallel tool burst card uses a concise accessible title and compact ChatTimelineProcessTool rows', () => {
  const cards = read('ios/Sources/UI/ChatCardsAndSheets.swift');
  assert.match(cards, /private var compactBurstTitle: String/);
  assert.doesNotMatch(cards, /项工具操作 · 点击收起/,
    'disclosure instructions must not compete with the tool purpose in the title');
  const titleStart = cards.indexOf('Text(compactBurstTitle)');
  assert.ok(titleStart > 0);
  assert.match(cards.slice(titleStart, titleStart + 280), /\.lineLimit\(dynamicType\.isAccessibilitySize \? nil : 1\)/,
    'compact titles must expand at accessibility text sizes');
  assert.match(cards, /ChatTimelineProcessTool\(/, 'expanded burst card must reuse compact ChatTimelineProcessTool');
  const expandedIdx = cards.indexOf('if isExpanded {');
  const expandedBlock = cards.slice(expandedIdx, expandedIdx + 700);
  assert.doesNotMatch(expandedBlock, /DSHToolActivityCard\(/, 'legacy bloated DSHToolActivityCard must not be used in expanded burst card');
});

test('P4 & P5: Tool header pins trailingStatus without ViewThatFits wrap; thinking header aligns cleanly with live timer', () => {
  const timeline = read('ios/Sources/UI/ChatTimelineComponents.swift');
  const headerIdx = timeline.indexOf('private func headerRow(intent:');
  const headerBlock = timeline.slice(headerIdx, headerIdx + 1450);
  assert.doesNotMatch(headerBlock, /ViewThatFits\(in:\s*\.horizontal\)/, 'headerRow must not fall back to left-aligned VStack orphaning chevron');
  assert.match(headerBlock, /if horizontalSizeClass == \.compact[\s\S]*?intentTextAndPill[\s\S]*?trailingStatus/,
    'compact screens give the task title a full row and move status below it');
  assert.match(headerBlock, /trailingStatus[\s\S]*\.layoutPriority\(1\)/,
    'regular-width rows keep trailing status pinned without compressing the title');

  assert.match(timeline, /var startedAt: Date\? = nil/, 'ChatThinkingDisclosure must support live startedAt timer');
  assert.match(timeline, /ToolElapsedLabel\(startedAt:\s*startedAt\)/, 'streaming thinking must render live elapsed seconds');

  const streaming = read('ios/Sources/UI/ChatStreamingViews.swift');
  assert.match(streaming, /startedAt:\s*liveStream\.activeThinkingStartedAt \?\? liveStream\.startedAt/, 'streaming segment must pass per-phase activeThinkingStartedAt to ChatThinkingDisclosure');
});

test('P6 & Web Composer Parity: compact controls, real model name, collapsible QueueDock, and integrated telemetry', () => {
  const composer = read('ios/Sources/UI/ChatComposerBarView.swift');
  assert.match(composer, /ToolIntentPresenter\.shortModelName\(nextModel\)/, 'composerModelButton must display actual model short name');
  assert.match(composer, /private var composerPermissionButton: some View/, 'permission mode control must live in composer control row');
  assert.match(composer, /let showRows = queuedRows\.count == 1 \|\| queueExpanded/, 'QueueDock must collapse when 2+ items are queued');
  assert.match(composer, /计划模式：描述目标，模型将先给出方案…/, 'Plan mode should swap composer placeholder instead of adding a top banner');

  const hstackIdx = composer.indexOf('HStack(spacing: 2) {');
  const dockIdx = composer.indexOf('ChatSessionMetricsButton(');
  assert.ok(hstackIdx > 0 && dockIdx > hstackIdx);
  const cardEndIdx = composer.indexOf('.dsElevation(composerFocused ? .floating : .card)');
  assert.ok(dockIdx < cardEndIdx, 'Telemetry belongs inside the composer card');

  const streaming = read('ios/Sources/UI/ChatStreamingViews.swift');
  assert.match(streaming, /streamMetrics\.bytesPerSecond >= 1024/, 'sub-KiB rates (<1024 B/s) must format as B/s instead of 0.x KiB/s');
  assert.match(streaming, /if hasVisibleMetrics \{\s*metricsButton/,
    'idle telemetry with no measured data must not reserve an empty dock');
  assert.match(streaming, /if contextTokens != nil \{[\s\S]*?Label\(contextLabel, systemImage: "text.alignleft"\)/,
    'context telemetry must appear only for measured input token usage');
  assert.doesNotMatch(streaming, /速率 —|上下文 —/,
    'missing telemetry must not clutter the conversation with placeholders');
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

test('Latest navigation clears reading restoration and honors an explicit tap during scroll deceleration', () => {
  const scroll = read('ios/Sources/UI/ChatScrollAnchorController.swift');
  const start = scroll.indexOf('func returnToLatest(');
  const end = scroll.indexOf('func requestTailScroll(', start);
  assert.ok(start > 0 && end > start);
  const jump = scroll.slice(start, end);
  assert.match(jump, /pendingSearchMessageID = nil/);
  assert.match(jump, /pendingReaderMessageID = nil/);
  assert.match(jump, /restoringReaderPosition = false/);
  assert.match(jump, /followsLiveOutput = true[\s\S]*?requestTailScroll\(using: proxy, userInitiated: true\)/,
    'explicit navigation must use the deferred tail scroll after its dock disappears');
  assert.match(scroll.slice(end), /userInitiated \|\| !scrollPosition\.isUserInteracting/,
    'automatic follow must respect manual scrolling while an explicit latest tap can override deceleration');
});

test('Streaming performance & anti-jitter: no double-render lastProgressDate, non-animated tail-scroll, decoupled telemetry, and bounded live markdown', () => {
  const streaming = read('ios/Sources/UI/ChatStreamingViews.swift');
  assert.doesNotMatch(streaming, /@State private var lastProgressDate/, 'StreamingTurnRow must not mutate @State lastProgressDate on every delta');
  assert.doesNotMatch(streaming, /\.animation\(reduceMotion \? nil : DS\.Motion\.micro, value: liveStream\.phase\)/, 'provisionalTimeline must not implicitly animate whole VStack on phase transitions');
  assert.match(streaming, /if !isComplete && raw\.utf8\.count > StreamingMarkdownPresentation\.maxInlineParseBytes/, 'long live tails must bypass per-token AttributedString(markdown:) parsing');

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
  assert.doesNotMatch(streaming, /Text\("▏"\)/, 'inline cursor must not force a new line as the paragraph fills');
  assert.doesNotMatch(streaming, /Text\(" ▎"\)/);

  const timeline = read('ios/Sources/UI/ChatTimelineComponents.swift');
  assert.match(read("ios/Sources/UI/ChatThinkingPresentation.swift"), /utf8\.index\(utf8\.endIndex, offsetBy: -previewByteLimit/, 'ultra-long thinking must slice by O(1) UTF-8 bytes');

  const chatView = read('ios/Sources/UI/ChatView.swift');
  assert.match(chatView, /if topPill == \.telemetry[\s\S]*?LiveChatMetricsRow\(stream: stream\)/, 'top telemetry pill must observe liveMetrics via LiveChatMetricsRow');
});

test('Round 2 deep streaming optimization: row inset parity, incremental liveTail, live syntax highlighting, 3-zone scroll quantizer, and O(1) projection', () => {
  const streaming = read('ios/Sources/UI/ChatStreamingViews.swift');
  assert.match(streaming, /\(lhs\.isComplete \|\| lhs\.phaseAccent == rhs\.phaseAccent\)/, 'sealed StreamingTextSegmentCard must not re-render when phaseAccent changes');
  assert.match(streaming, /\.frame\(maxWidth: \.infinity, alignment: \.leading\)\s*\.padding\(\.vertical, 2\)\s*\.onChange\(of: liveStream\.contentByteCount\)/, 'StreamingTurnRow outer insets must match settled messageRow pixel-for-pixel');
  const chatRows = read('ios/Sources/UI/ChatView.swift')
  assert.match(chatRows, /\.padding\(\.horizontal, isUser \? 8 : 0\)\s*\.padding\(\.vertical, 2\)/, 'settled assistant rows match live cards')
  assert.doesNotMatch(streaming + chatRows, /\.padding\(\.horizontal, (combines|groups)ThoughtAndReply/, 'no double inset on mixed groups')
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
  assert.match(chatView, /let crossedAway = \(old < 40\) != \(next < 40\)/, 'ChatBottomDistance quantizer must track exact < 40 jump-pill boundary');
  assert.match(chatView, /StreamPhaseIndicatorDot\(streamMetrics: stream\.liveMetrics\)/);

  const ordering = read('ios/Sources/UI/ChatTimelineOrdering.swift');
  assert.match(ordering, /previous\.snapshot\.sessionActivities == sessionActivities/, 'ChatTranscriptProjection must short-circuit when only unrelated background sessions mutate');
  assert.match(ordering, /DSChatControlText\.hasVisibleAssistantContent\(item\.content\)/);

  const host = read('ios/Sources/Runtime/LocalAgentHost.swift');
  assert.match(host, /private static func isChronologicallyOrdered\(/, 'upsertChronologicalMessage must use O(1) tail fast path before falling back to sortSessionMessages');
});

test('IMG_1222/1223 real-device audit: bounded reasoning output, chronological continuation badge, smart burst subtitle, compact tool alignment, and auto-dismiss toast', () => {
  const entry = read('kernel/runtime/dsh-ios-entry.mjs');
  assert.match(entry, /deepSeekRequestPolicy\(\{[\s\S]*?officialEndpoint: officialDeepSeek,[\s\S]*?model,[\s\S]*?effort: dshReasoningEffort/,
    'official and compatible DeepSeek routes must receive the selected effort and bounded output policy');

  const chatView = read('ios/Sources/UI/ChatView.swift');
  const thinkingIdx = chatView.indexOf('ChatThinkingDisclosure(content: msg.reasoning');
  const contIdx = chatView.indexOf('if recovery.showsIncomplete {');
  assert.ok(thinkingIdx > 0 && contIdx > thinkingIdx, 'needsContinuation badge must render below ChatThinkingDisclosure, not above it');
  assert.match(chatView, /\.task\(id: actionStatus\)/, 'transient actionStatus banners must auto-dismiss');

  const cards = read('ios/Sources/UI/ChatCardsAndSheets.swift');
  const previewStart = cards.indexOf('private var collapsedPreviewSteps:');
  const previewEnd = cards.indexOf('private var recentActionSteps:', previewStart);
  assert.ok(previewStart > 0 && previewEnd > previewStart);
  const preview = cards.slice(previewStart, previewEnd);
  assert.match(preview, /guard !allCompleted else \{ return \[\] \}/,
    'successful bursts must collapse to a receipt instead of repeating every step');
  assert.match(preview, /\$0\.id == failedID \|\| \$0\.id == notExecutedID \|\| \$0\.id == runningID/,
    'failed, not-executed and active purposes must remain available in the collapsed preview');

  const statusStart = cards.indexOf('private var statusTint: Color');
  const statusEnd = cards.indexOf('private var compactHeaderLeading:', statusStart);
  const status = cards.slice(statusStart, statusEnd);
  assert.match(status, /stats\.failed > 0 && stats\.completed == 0[\s\S]*?statusDanger/);
  assert.match(status, /stats\.failed > 0 \|\| stats\.notExecuted > 0 \|\| stats\.cancelled > 0 \|\| stats\.unknown > 0[\s\S]*?statusWarning/,
    'mixed, cancelled and unconfirmed receipts must not appear green');
  assert.match(status, /return allCompleted \? DS\.Color\.statusSuccess : \.secondary/);

  const timeline = read('ios/Sources/UI/ChatTimelineComponents.swift');
  const compactIdx = timeline.indexOf('struct ChatTimelineCompactTool: View {');
  const compactSlice = timeline.slice(compactIdx, compactIdx + 1200);
  assert.doesNotMatch(compactSlice, /ViewThatFits\(in:\s*\.horizontal\)/, 'ChatTimelineCompactTool must not use an unstable fit fallback');
  assert.match(timeline, /if horizontalSizeClass == \.compact && !dynamicType\.isAccessibilitySize[\s\S]*?leadingContent[\s\S]*?trailingStatus/,
    'compact tool titles receive the full width and status moves onto a second row');

  const ordering = read('ios/Sources/UI/ChatTimelineOrdering.swift');
  assert.match(ordering, /case \.tool, \.toolBurst:\s*lastAnswerID = nil/, 'ReplyChrome must not attach final-reply footer to intermediate pre-tool narrations');
});

test('IMG_1226/1227/1228 real-device audit: no middle filename or 已更新 filler, deduplicated tool error banner, localized step-preview burst card, non-truncating permission chip, and deletable untangled conversations', () => {
  const presenter = read('ios/Sources/UI/ToolIntentPresenter.swift');
  assert.doesNotMatch(presenter, /parts\.append\("已更新"\)/, 'outcomeMetric must not append redundant 已更新 filler');
  assert.doesNotMatch(presenter, /parts\.append\("执行完成"\)/, 'outcomeMetric must not append redundant 执行完成 filler');
  assert.match(presenter, /public static func localizedToolBadge\(for toolName: String\)/);
  assert.match(presenter, /public static func editDiffCounts\(for activity: DSHToolActivity\)/);

  const timeline = read('ios/Sources/UI/ChatTimelineComponents.swift');
  const intentPillIdx = timeline.indexOf('private func intentTextAndPill(');
  const trailingIdx = timeline.indexOf('private func trailingStatus(', intentPillIdx);
  assert.ok(intentPillIdx > 0 && trailingIdx > intentPillIdx);
  assert.doesNotMatch(timeline.slice(intentPillIdx, trailingIdx), /intent\.targetPill/, 'collapsed process tool row must not render middle filename pill');

  const compactLeadIdx = timeline.indexOf('private var leadingContent: some View {');
  const compactTrailIdx = timeline.indexOf('private var trailingStatus: some View {', compactLeadIdx);
  assert.ok(compactLeadIdx > 0 && compactTrailIdx > compactLeadIdx);
  assert.doesNotMatch(timeline.slice(compactLeadIdx, compactTrailIdx), /intent\.targetPill/, 'compact tool row must not render middle filename pill');
  assert.match(timeline, /if !activity\.result\.isEmpty && !isInlineShortFailure/, 'short tool errors must not duplicate in a second result box');

  const cards = read('ios/Sources/UI/ChatCardsAndSheets.swift');
  assert.match(cards, /private var localizedToolPills:/, 'DSHToolBurstCard must display localized Chinese tool badges');
  assert.match(cards, /private var collapsedPreviewSteps:/, 'DSHToolBurstCard must show concise collapsed step previews');
  const explanationIdx = cards.indexOf('struct ToolIntentExplanation: View {');
  const explanationEnd = cards.indexOf('public struct DSHToolActivityCard:', explanationIdx);
  assert.doesNotMatch(cards.slice(explanationIdx, explanationEnd), /本步目的：/, 'ToolIntentExplanation must not repeat header purpose');

  const composer = read('ios/Sources/UI/ChatComposerBarView.swift');
  const permIdx = composer.indexOf('private var composerPermissionButton: some View {');
  const permSlice = composer.slice(permIdx, permIdx + 1200);
  assert.match(permSlice, /"自动"[\s\S]*?"只读"[\s\S]*?"审批"/, 'composerPermissionButton must use compact 2-char labels');

  const conv = read('ios/Sources/UI/UnifiedConversationsTabView.swift');
  assert.match(conv, /private func threadHasActiveConversation\(/, 'conversations tab must filter out unstarted empty bots');
  assert.match(conv, /private func deleteConfirmedTopic\(/, 'conversations tab must support deleting conversations');
  assert.match(conv, /private func formatRelativeActivity\(/, 'conversations tab must format relative dates instead of time-only');
  assert.match(conv, /private func cleanEmptyChildTopics\(/, 'conversations tab must support one-tap empty child topic cleanup');
  const recentRowIdx = conv.indexOf('private func recentTopicRow(');
  const recentLabelIdx = conv.indexOf('private func recentTopicRowLabel(', recentRowIdx);
  assert.ok(recentRowIdx > 0 && recentLabelIdx > recentRowIdx);
  assert.match(conv.slice(recentRowIdx, recentLabelIdx), /\.swipeActions\(edge: \.trailing, allowsFullSwipe: false\)/, 'recentTopicRow must provide trailing swipe-to-delete');

  assert.match(presenter, /public let addedLines: Int/, 'IntentPresentation must cache addedLines for O(1) rendering');
  assert.match(presenter, /obj\["patch_text"\]/, 'microDiff must parse apply_patch patch_text payloads');
  assert.match(cards, /private var compactCategoryStrip: some View/, 'DSHToolBurstCard must place localized category pills in a dedicated strip below header');

  assert.match(timeline, /extension ChatTimelineProcessTool: Equatable/, 'ChatTimelineProcessTool must conform to Equatable');
  assert.match(timeline, /extension ChatTimelineCompactTool: Equatable/, 'ChatTimelineCompactTool must conform to Equatable');

  const streaming = read('ios/Sources/UI/ChatStreamingViews.swift');
  assert.match(streaming, /\.onChange\(of: liveStream\.reasoningByteCount\)/, 'StreamingTurnRow must follow expanded live thinking growth');
  assert.match(streaming, /ToolIntentPresenter\.localizedToolBadge\(for: name\)\.label/, 'live metrics dock must localize tool names');

  const chatView = read('ios/Sources/UI/ChatView.swift');
  assert.match(chatView, /msg\.content\.contains\("files\/"\)/, 'ChatView must fast-path MessageWorkspaceFileCards');
  assert.match(chatView, /"apply_patch", "patch"/, 'timelineToolFileAction must support apply_patch files');
});

test('18-item deep streaming & chat UI audit: hot-path O(1) caches, retry priority, responsive layout, and visual polish', () => {
  const models = read('ios/Sources/Runtime/AgentModels.swift');
  assert.match(models, /public private\(set\) var activeThinkingStartedAt: Date\?/, '#6: StreamingTurnState must expose activeThinkingStartedAt');
  assert.match(models, /public private\(set\) var activeStepStartedAt: Date\?/, '#6: StreamingTurnState must track per-step activeStepStartedAt');
  assert.match(models, /segment\.characterCount = text\.count/, '#1: sealed segments recount graphemes spanning stream deltas');

  const streaming = read('ios/Sources/UI/ChatStreamingViews.swift');
  assert.match(streaming, /struct StreamingTurnRow: View, Equatable/, '#2: StreamingTurnRow must conform to Equatable');
  assert.match(streaming, /private static func cachedGutterNumbers\(startLine: Int, lineCount: Int\)/, '#3: live code gutter numbers must be cached');
  assert.match(streaming, /startedAt: liveStream\.phaseStartedAt/, '#6: running status timer must use the current phase start');
  assert.match(streaming, /\.frame\(minWidth: DS\.Space\.minTap, minHeight: DS\.Space\.minTap\)/, '#16: live code copy button must maintain stable height');
  assert.doesNotMatch(streaming, /inferredContextWindowTokens|contextRatio/,
    '#17: context usage must not imply a capacity from an unverified model-name guess');

  const header = read('ios/Sources/UI/ChatCockpitHeaderView.swift');
  assert.match(header, /StreamPhaseIndicatorDot\(streamMetrics:\s*host\.liveStream\(for:\s*activeSessionId\)\.liveMetrics\)/, '#9: cockpit header must use phase-colored StreamPhaseIndicatorDot');
  assert.match(header, /\.task\(id:\s*showsLiveTelemetry\)/, '#9: cockpit header telemetry toggle must use cancellable .task(id:)');

  const composer = read('ios/Sources/UI/ChatComposerBarView.swift');
  assert.match(composer, /let isBusyDrafting = host\.isSessionStreaming\(activeSessionId\)/, '#11: composer must hide secondary left chips while drafting during an active stream');

  const trajectory = read('ios/Sources/UI/ChatSessionTrajectoryAndPlugins.swift');
  assert.match(trajectory, /compactMessageTimestamp\(/, '#13: message footers must render compact timestamps');
  assert.match(trajectory, /return "累计 \\\(total\)"/, '#14: assistant footer must clearly label cumulative session usage without repeating cache%');

  const ordering = read('ios/Sources/UI/ChatTimelineOrdering.swift');
  assert.match(ordering, /let approvalSummariesByToolID:\s*\[String:\s*String\]/, '#4: snapshot must precompute approvalSummariesByToolID');
  assert.match(ordering, /let maxActivitySequence:\s*Int/, '#4: snapshot must precompute maxActivitySequence');
  assert.match(ordering, /let runningTurnIDs:\s*Set<String>/, '#4: snapshot must precompute runningTurnIDs');
  assert.match(ordering, /let dayDividerLabelsByRowID:\s*\[String:\s*String\]/, '#13: snapshot must precompute cross-day divider labels');

  const chatView = read('ios/Sources/UI/ChatView.swift');
  assert.match(chatView, /if visibleReaderMessageID != candidate\.id \{\s*visibleReaderMessageID = candidate\.id/, '#5: reader visibility preference change must deduplicate writes');
  const flowStart = chatView.indexOf('private func chatFlowStatus<');
  const flowEnd = chatView.indexOf('private func flowStatusRow(', flowStart);
  assert.ok(flowStart > 0 && flowEnd > flowStart);
  const flowSlice = chatView.slice(flowStart, flowEnd);
  const retryIdx = flowSlice.indexOf('host.retryRequests[sessionId]');
  const runningIdx = flowSlice.indexOf('else if running');
  assert.ok(retryIdx > 0 && runningIdx > retryIdx, '#7: retryRequests must take precedence over running in chatFlowStatus');
  assert.match(chatView, /@State var dismissedCancelledBannerSession: String\?/, '#8: cancelled banner must support manual & timed dismissal');
  assert.match(chatView, /max\(240,\s*min\(520,\s*\(conversationWidth > 0 \? conversationWidth : 390\) \* 0\.84\)\)/, '#12: user bubbles must enforce responsive 84% max-width cap');
  assert.match(chatView, /timeline\.dayDividerLabelsByRowID\[row\.id\]/, '#13: timeline must render cross-day divider capsules');
  assert.match(chatView, /!current\.contains\("失败"\)/, '#18: actionStatus auto-dismiss must cover all non-error confirmation notices');
});

test('IMG_1229/1230/1231 real-device audit: zombie turn deadlock recovery, auto-title from first message, live thinking timer, and UI polish', () => {
  const entry = read('kernel/runtime/dsh-ios-entry.mjs');
  assert.match(entry, /async function forceDetachStuckTurn\(id\)/, 'kernel must provide async forceDetachStuckTurn to prevent permanent session deadlocks');
  assert.match(entry, /existingTurn && \(existingTurn\.done \|\| \(existingTurn\.abortRequestedAt && Date\.now\(\) - existingTurn\.abortRequestedAt >= 1_500\)\)/, 'chat.send must auto-detach done or stale aborted turns after grace window');
  assert.match(entry, /if \(runtime\.activeTurns\.get\(id\) === turn\)/, 'startTurn finally block must not delete a replacement turn from activeTurns');
  assert.match(entry, /if \(!turn\.detached\)/, 'detached turns must not double-emit chat.done');
  assert.match(entry, /activeTurn\.abortRequestedAt = Date\.now\(\)/, 'chat.abort must stamp abortRequestedAt before awaiting bounded whenIdle');
  assert.match(entry, /if \(turn\) turn\.abortRequestedAt = Date\.now\(\)/, 'agent.suspend must stamp abortRequestedAt on interrupted turns');

  const profiles = read('ios/Sources/Runtime/BotExtensionsAndProfiles.swift');
  assert.match(profiles, /public static func isPlaceholderThreadTitle\(/, 'BotThreadStore must detect 新话题 N placeholders');
  assert.match(profiles, /public static func synthesizedThreadTitle\(/, 'BotThreadStore must synthesize concise titles from first user message');
  assert.match(profiles, /public func autoTitleThreadIfPlaceholder\(/, 'BotThreadStore must auto-rename placeholder threads');

  const host = read('ios/Sources/Runtime/LocalAgentHost.swift');
  assert.match(host, /BotThreadStore\.shared\.autoTitleThreadIfPlaceholder\(/, 'sendMessage must auto-title placeholder threads on first send');
  assert.match(host, /retireInterruptedRecovery\(for: targetSessionId\)/, 'sendMessage must retire interrupted state once chat.send succeeds');

  const composer = read('ios/Sources/UI/ChatComposerBarView.swift');
  assert.match(composer, /actionStatus = "未提交：\\\(reason\)"/, 'composer must surface concrete rejection reason instead of opaque generic text');

  const cards = read('ios/Sources/UI/ChatCardsAndSheets.swift');
  assert.match(cards, /let effectiveNow = max\(now, Date\(\)\)/, 'ToolElapsedLabel must always render non-empty Text so ChatActivityClockView.onAppear fires');

  const clock = read('ios/Sources/UI/ChatActivityClock.swift');
  assert.match(clock, /ZStack \{\s*content\(clock\.now\)\s*\}/, 'ChatActivityClockView must wrap content in ZStack for reliable onAppear');

  const header = read('ios/Sources/UI/ChatCockpitHeaderView.swift');
  assert.match(header, /\.frame\(width: DS\.Space\.minTap, height: DS\.Space\.minTap\)/, 'top nav phase dot must sit snugly beside topic title');

  const streaming = read('ios/Sources/UI/ChatStreamingViews.swift');
  assert.match(streaming, /if streamMetrics\.bytesPerSecond >= 16/, 'dock must not display misleading 1 B/s low-rate readings');
});




test('session environment isolates shared actions and counts only current topic receipts', () => {
  const menu = read('ios/Sources/UI/ChatSessionMenu.swift');
  const center = read('ios/Sources/UI/CapabilityCenterView.swift');
  assert.match(menu, /case \.memory, \.connectors, \.terminal,[^\n]*\.files,[^\n]*\.browser,[^\n]*:\s*if context\.isPrivate \{ return nil/);
  assert.match(center, /turnReceipts\.filter \{ \$0\.sessionId == session \}/);
  assert.match(center, /if !privateScope \{\s*Section\("本机运行环境"\)/);
  assert.match(center, /ISHRootfsStore\.shared\.hasRootDirectory\(\)/);
  assert.doesNotMatch(center, /ISHRootfsStore\.shared\.status\(/);
});

test('approval, recovery, tool suggestions and navigation share one priority order', () => {
  const chat = read('ios/Sources/UI/ChatView.swift');
  const timeline = read('ios/Sources/UI/ChatTimelineComponents.swift');
  assert.match(chat, /if sessionApprovals\.isEmpty && sessionQuestions\.isEmpty \{\s*chatFlowStatus \{\s*if let suggestion = suggestedToolActivity \{\s*toolchainHint\(suggestion\)\s*\} else if !isLocked/);
  assert.match(chat, /navigation\.nextFailure\[index\]/);
  assert.match(chat, /selectedTimelineStepID\?\.hasPrefix\("tool-"\) == true[\s\S]*?!host\.isSessionStreaming\(activeSessionId\)\s*&& timeline\.navigation\.needsReviewCount > 0/);
  assert.match(timeline, /if isToolRecord \{ onStep\(position\) \} else \{ onOpenTrajectory\(\) \}/);
  assert.match(timeline, /定位下一项异常.*onStep\(nextFailure\)/);
  assert.match(chat, /ChatAssistantIdentity\(name: liveBot.name, timestamp: receipts.*\n\s*ChatTurnToolSummary/);
});
