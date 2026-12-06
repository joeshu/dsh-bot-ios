import assert from 'node:assert/strict'
import test from 'node:test'
import { toolIntentMetadata, ToolDraftTracker, isGenericToolIntent, ToolIntentDiagnostics, ToolParentLinks } from '../runtime/chat-tool-outcome.mjs'

const frame = (id, delta, { attempt = 'a', index = 0, name = 'python_exec' } = {}) => ({
  attemptId: attempt, type: 'chunk', chunk: { type: 'tool-call-delta', id, index, name, argumentsDelta: delta },
})

test('late explicit task declaration survives a large code argument and Unicode', () => {
  const raw = JSON.stringify({ code: 'x'.repeat(100_000), purpose: '检查鉴权头是否传递到分片请求' })
  assert.deepEqual(toolIntentMetadata(raw, 'python_exec'), {
    version: 1, summary: '检查鉴权头是否传递到分片请求', source: 'argument',
  })
  assert.equal(toolIntentMetadata({ purpose: '😀'.repeat(300) }, 'python_exec').summary, '😀'.repeat(160))
})

test('purpose semantics are tool-specific and never inferred from code or nested content', () => {
  assert.equal(toolIntentMetadata({ description: 'A document heading', content: '...' }, 'write'), undefined)
  assert.equal(toolIntentMetadata({ description: '检查鉴权传递' }, 'run_code').summary, '检查鉴权传递')
  for (const args of [{ code: 'assert True; open("a.py")' }, { content: { purpose: '假的用途' } }, { purpose: '读取文件' }]) {
    assert.equal(toolIntentMetadata(args, 'python_exec'), undefined)
  }
  assert.equal(toolIntentMetadata('{bad json', 'run_code'), undefined)
})

test('only an explicit first-line script purpose can serve as a legacy declaration', () => {
  assert.equal(toolIntentMetadata({ code: '# purpose: 检查请求头\nprint(1)' }, 'run_code').source, 'explicitComment')
  assert.equal(toolIntentMetadata({ code: 'print(1)\n# purpose: 检查请求头' }, 'run_code'), undefined)
})

test('interleaved parallel drafts keep task explanations and counters isolated', () => {
  const tracker = new ToolDraftTracker()
  tracker.push(frame('one', '{"purpose":"检查'), 0)
  tracker.push(frame('two', '{"purpose":"修改', { index: 1 }), 1)
  const one = tracker.push(frame('one', '请求头"}'), 130)
  const two = tracker.push(frame('two', '重试逻辑"}', { index: 1 }), 131)
  assert.equal(one.preview, '检查请求头')
  assert.equal(two.preview, '修改重试逻辑')
  assert.notEqual(one.draftId, two.draftId)
  tracker.complete('one')
  assert.equal(tracker.size, 1)
  tracker.clear()
  assert.equal(tracker.size, 0)
})

test('streaming scan finds a late field after long code without keeping its contents', () => {
  const tracker = new ToolDraftTracker()
  tracker.push(frame('one', '{"code":"'), 0)
  for (let i = 0; i < 20; i++) tracker.push(frame('one', 'x'.repeat(10_000)), i)
  const result = tracker.push(frame('one', '","description":"检查 URL 拼接"}', { name: 'run_code' }), 200)
  assert.equal(result.preview, '检查 URL 拼接')
  assert.equal(result.intent.summary, '检查 URL 拼接')
  assert.ok(result.argChars > 200_000)
  assert.equal(JSON.stringify(result).includes('xxxx'), false)
})

test('split escapes are decoded only when the complete top-level string arrives', () => {
  const tracker = new ToolDraftTracker()
  const raw = '{"payload":{"purpose":"不要显示"},"purpose":"检查 \\"file\\" 与 \\u8def径"}'
  let result
  for (let i = 0; i < raw.length; i++) result = tracker.push(frame('one', raw[i]), i * 121)
  assert.equal(result.preview, '检查 "file" 与 路径')
})

test('retries retire old attempts and anonymous legacy frames never steal a draft', () => {
  const tracker = new ToolDraftTracker()
  tracker.push(frame('same', '{"purpose":"旧任务"}'), 0)
  const retry = tracker.push(frame('same', '{"purpose":"新任务"}', { attempt: 'b' }), 1)
  assert.equal(retry.preview, '新任务')
  assert.equal(tracker.size, 1)
  assert.equal(tracker.push({ chunk: { type: 'tool-call-delta', name: 'read', argumentsDelta: '{}' } }), undefined)
})

test('a late provider id binds to the existing indexed draft and can be retired', () => {
  const tracker = new ToolDraftTracker()
  tracker.push(frame(undefined, '{"purpose":"检查'), 0)
  const result = tracker.push(frame('real-id', '配置"}'), 130)
  assert.equal(result.preview, '检查配置')
  assert.equal(tracker.size, 1)
  tracker.complete('real-id')
  assert.equal(tracker.size, 0)
})

test('draft retention is bounded under a malformed or excessive parallel stream', () => {
  const tracker = new ToolDraftTracker()
  for (let i = 0; i < 100; i++) tracker.push(frame(`id-${i}`, '{', { index: i }), i)
  assert.equal(tracker.size, 32)
})


test('late frames from a retired attempt cannot replace the current task', () => {
  const tracker = new ToolDraftTracker()
  tracker.push({ ...frame('old', '{"purpose":"旧任务"}'), revision: 2 }, 0)
  tracker.clear(3)
  tracker.push({ ...frame('new', '{"purpose":"新任务"}', { attempt: 'b' }), revision: 5 }, 130)
  assert.equal(tracker.push({ ...frame('old', '{}'), revision: 4 }, 260), undefined)
  tracker.clear(3) // a delayed end frame must not retire the newer attempt
  assert.equal(tracker.size, 1)
})


test('action-only file descriptions are filtered while concrete task purposes remain available', () => {
  for (const purpose of ['读取 migu.py', '读取并分析 migu.py', '写入 files/report.md', 'Read the file migu.py', '运行 Python 脚本', '读取 migu.py L120–180']) {
    assert.equal(isGenericToolIntent(purpose), true, purpose)
    assert.equal(toolIntentMetadata({purpose}, 'read'), undefined, purpose)
  }
  for (const purpose of ['读取 migu.py 以定位鉴权头丢失位置', '确认鉴权头是否传递到分片请求', '为分片请求补齐鉴权头', 'Read config.json to locate the missing retry policy']) {
    assert.equal(isGenericToolIntent(purpose), false, purpose)
    assert.equal(toolIntentMetadata({purpose}, 'read').summary, purpose)
  }
})

test('coverage diagnostics distinguish missing, generic and invalid declarations without storing content', () => {
  const stats = new ToolIntentDiagnostics()
  stats.record({purpose:'定位鉴权头丢失位置', code:'sensitive-script'}, 'python_exec')
  stats.record({purpose:'读取 migu.py'}, 'read')
  stats.record({}, 'read')
  stats.record('{bad json', 'read')
  stats.recordParentLink(true)
  stats.recordParentLink(false)
  const snapshot = stats.snapshot()
  assert.equal(snapshot.total, 4)
  assert.equal(snapshot.supplied, 1)
  assert.equal(snapshot.genericRate, 0.25)
  assert.equal(snapshot.missingRate, 0.25)
  assert.equal(snapshot.invalid, 1)
  assert.equal(snapshot.unresolvedParentLinks, 1)
  assert.ok(snapshot.averageParseMs >= 0)
  assert.ok(snapshot.maxParseMs >= snapshot.averageParseMs)
  assert.equal(JSON.stringify(snapshot).includes('sensitive-script'), false)
  assert.equal(JSON.stringify(snapshot).includes('鉴权'), false)
})

test('parent task links require exact root identity and remain unknown across turns or collisions', () => {
  const links = new ToolParentLinks()
  const root = {type:'tool/call',seq:1,data:{callId:'root',name:'run_code',arguments:JSON.stringify({description:'定位请求头丢失位置'})}}
  const child = {rootCallId:'root',parentCallId:'root',subCallId:'child',name:'read',arguments:{path:'a.py'}}
  links.note(root)
  assert.deepEqual(links.resolve(child), {activityId:'dsh-tool-1',summary:'定位请求头丢失位置'})
  assert.equal(links.resolve({...child,rootCallId:'another'}), undefined)
  links.note({type:'tool/ptc-dispatch-start',seq:2,data:child})
  assert.equal(links.resolve({...child,parentCallId:'child'}).activityId, 'dsh-tool-2')
  links.note({...root,seq:3})
  assert.equal(links.resolve(child), undefined)
  links.note({type:'turn/end',seq:4})
  assert.equal(links.resolve({...child,parentCallId:'child'}), undefined)
})
