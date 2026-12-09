import { constants, copyFileSync, cpSync, existsSync, lstatSync, mkdirSync, readFileSync, readdirSync, realpathSync, renameSync, rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { createHash, randomUUID } from 'node:crypto'

function copyMissingResources(source, target) {
  for (const entry of readdirSync(source, { withFileTypes: true })) {
    const from = join(source, entry.name)
    const to = join(target, entry.name)
    if (entry.isSymbolicLink() || (!entry.isFile() && !entry.isDirectory())) {
      throw new Error(`旧技能包含不支持的文件 ${entry.name}`)
    }
    if (entry.isDirectory()) {
      try { mkdirSync(to) } catch (error) { if (error.code !== 'EEXIST') throw error }
      const info = lstatSync(to)
      if (info.isSymbolicLink() || !info.isDirectory()) throw new Error(`技能资源目录冲突 ${entry.name}`)
      copyMissingResources(from, to)
    } else {
      try { copyFileSync(from, to, constants.COPYFILE_EXCL) } catch (error) {
        if (error.code !== 'EEXIST') throw error
        const info = lstatSync(to)
        if (info.isSymbolicLink() || !info.isFile()) throw new Error(`技能资源文件冲突 ${entry.name}`)
      }
    }
  }
}

// Keep a durable per-source receipt so deleting a migrated skill does not
// silently restore it on the next boot. Failed copies remain retryable.
export function migrateLegacySkills({ workspace, files, sources, onError = () => {} }) {
  const destination = join(files, 'skills')
  const ledgerPath = join(workspace, '.skill-migration-v2.json')
  let ledger = {}
  if (existsSync(ledgerPath)) {
    try {
      ledger = JSON.parse(readFileSync(ledgerPath, 'utf8'))
      if (!ledger || typeof ledger !== 'object' || Array.isArray(ledger)) throw new Error('invalid migration receipt')
    } catch (error) {
      onError(`无法读取技能迁移记录：${error.message}`)
      return 0
    }
  }
  try {
    mkdirSync(destination, { recursive: true })
    if (lstatSync(destination).isSymbolicLink() || realpathSync(destination) !== join(realpathSync(files), 'skills')) {
      throw new Error('技能目录不是工作区内的普通目录')
    }
  } catch (error) {
    onError(`无法准备技能目录：${error.message}`)
    return 0
  }
  let migrated = 0
  for (const { id, directory } of sources) {
    let entries
    try { entries = readdirSync(directory, { withFileTypes: true }) } catch (error) {
      if (error.code !== 'ENOENT') onError(`无法读取旧技能目录 ${directory}：${error.message}`)
      continue
    }
    for (const entry of entries) {
      if (entry.name.startsWith('.') || entry.isSymbolicLink()) continue
      const folder = entry.isDirectory() ? entry.name : entry.name.replace(/\.md$/i, '')
      if ((!entry.isDirectory() && (!entry.isFile() || !/\.md$/i.test(entry.name))) || !folder || folder.toLowerCase() === 'readme') continue
      const source = join(directory, entry.name)
      if (entry.isDirectory() && !existsSync(join(source, 'SKILL.md'))) continue
      const key = JSON.stringify([id, entry.name])
      if (ledger[key]) continue
      const target = join(destination, folder)
      const staging = join(destination, `.migration-pending-${createHash('sha256').update(key).digest('hex')}`)
      try {
        rmSync(staging, { recursive: true, force: true })
        if (entry.isDirectory() && existsSync(target) && !lstatSync(target).isSymbolicLink() && lstatSync(target).isDirectory()) {
          const original = join(source, 'SKILL.md')
          const installed = join(target, 'SKILL.md')
          // Older versions copied only SKILL.md. If the instructions still match,
          // repair missing supporting files without replacing any local edits.
          if (existsSync(installed) && !lstatSync(original).isSymbolicLink() && !lstatSync(installed).isSymbolicLink()
              && readFileSync(original).equals(readFileSync(installed))) {
            copyMissingResources(source, target)
          }
        }
        if (!existsSync(target)) {
          if (entry.isDirectory()) {
            cpSync(source, staging, {
              recursive: true,
              errorOnExist: true,
              filter: (path) => {
                if (lstatSync(path).isSymbolicLink()) throw new Error('旧技能包含符号链接，请手动迁移')
                return true
              },
            })
          } else {
            mkdirSync(staging)
            copyFileSync(source, join(staging, 'SKILL.md'))
          }
          // Publish the complete skill in one rename, with no empty final directory
          // left behind if the process stops before publication.
          try {
            if (!existsSync(target)) {
              renameSync(staging, target)
              migrated += 1
            }
          } catch (error) {
            if (error.code !== 'EEXIST' && error.code !== 'ENOTEMPTY') throw error
          }
        }
        ledger[key] = true
        const temporaryLedger = `${ledgerPath}.${randomUUID()}.tmp`
        try {
          writeFileSync(temporaryLedger, JSON.stringify(ledger), { mode: 0o600, flag: 'wx' })
          renameSync(temporaryLedger, ledgerPath)
        } finally {
          rmSync(temporaryLedger, { force: true })
        }
      } catch (error) {
        delete ledger[key]
        onError(`迁移技能 ${entry.name} 失败：${error.message}`)
      } finally {
        rmSync(staging, { recursive: true, force: true })
      }
    }
  }
  return migrated
}
