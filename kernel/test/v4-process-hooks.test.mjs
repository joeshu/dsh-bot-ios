import test from 'node:test'
import { EventEmitter } from 'node:events'
import assert from 'node:assert/strict'
import { attachProfileProcessHooks } from '../runtime/v4-profile-boot.mjs'

test('process failure and signal listeners belong to one profile lifecycle', () => {
  const proc = new EventEmitter()
  const unrelated = () => {}
  proc.on('SIGINT', unrelated)
  const codes = []
  for (let round = 0; round < 2; round++) {
    let removed = 0
    const cleanup = attachProfileProcessHooks(proc, code => codes.push(code), () => {
      const listener = () => {}
      proc.on('unhandledRejection', listener)
      return () => { removed++; proc.off('unhandledRejection', listener) }
    })
    assert.equal(proc.listenerCount('unhandledRejection'), 1)
    proc.emit('SIGTERM')
    proc.emit('SIGINT')
    cleanup()
    cleanup()
    assert.equal(removed, 1)
    assert.equal(proc.listenerCount('SIGTERM'), 0)
    assert.deepEqual(proc.listeners('SIGINT'), [unrelated])
    assert.equal(proc.listenerCount('unhandledRejection'), 0)
  }
  assert.deepEqual(codes, [0, 130, 0, 130])
})

test('failed failure-handler registration rolls back signal hooks', () => {
  const proc = new EventEmitter()
  assert.throws(() => attachProfileProcessHooks(proc, () => {}, () => { throw new Error('fixture') }), /fixture/)
  assert.equal(proc.listenerCount('SIGINT'), 0)
  assert.equal(proc.listenerCount('SIGTERM'), 0)
})
