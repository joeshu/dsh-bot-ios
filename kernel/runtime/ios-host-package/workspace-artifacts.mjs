import fs from 'node:fs'
import path from 'node:path'

const RICH_ARTIFACT_EXTS = new Set([
  '.png', '.jpg', '.jpeg', '.webp', '.gif', '.svg',
  '.html', '.htm', '.pdf', '.csv', '.json', '.md',
])
const MAX_SCAN_ENTRIES = 600
const MAX_SCAN_DEPTH = 3

function walkFiles(rootDir, currentDir, depth, out, counter) {
  if (depth > MAX_SCAN_DEPTH || counter.count >= MAX_SCAN_ENTRIES) return
  // A large workspace must not stall the IPC loop by materializing every
  // directory entry. Directories and hidden files also consume the scan budget.
  let dir
  try {
    dir = fs.opendirSync(currentDir)
    while (counter.count < MAX_SCAN_ENTRIES) {
      const entry = dir.readSync()
      if (!entry) break
      counter.count++
      if (entry.name.startsWith('.')) continue
      const full = path.join(currentDir, entry.name)
      if (entry.isDirectory()) {
        walkFiles(rootDir, full, depth + 1, out, counter)
      } else if (entry.isFile() && RICH_ARTIFACT_EXTS.has(path.extname(entry.name).toLowerCase())) {
        try {
          const st = fs.lstatSync(full)
          if (!st.isFile()) continue
          const rel = path.relative(rootDir, full).split(path.sep).join('/')
          out.set(rel, { mtimeMs: st.mtimeMs, size: st.size })
        } catch {}
      }
    }
  } catch {
    // Artifact discovery is best effort, including during concurrent renames.
  } finally {
    try { dir?.closeSync() } catch {}
  }
}

export function snapshotWorkspaceArtifacts(filesDir) {
  const map = new Map()
  if (!filesDir || !fs.existsSync(filesDir)) return map
  walkFiles(filesDir, filesDir, 0, map, { count: 0 })
  return map
}

export function diffWorkspaceArtifacts(filesDir, beforeMap, limit = 6) {
  if (!filesDir || !fs.existsSync(filesDir)) return []
  const afterMap = snapshotWorkspaceArtifacts(filesDir)
  const changed = []
  for (const [rel, info] of afterMap.entries()) {
    const prev = beforeMap?.get(rel)
    if (!prev || info.mtimeMs !== prev.mtimeMs || info.size !== prev.size) {
      changed.push({ path: `files/${rel}`, size: info.size })
    }
  }
  changed.sort((a, b) => a.path.localeCompare(b.path))
  return changed.slice(0, limit)
}

export function appendArtifactSummary(output, artifacts) {
  if (!Array.isArray(artifacts) || artifacts.length === 0) return String(output ?? '')
  const lines = artifacts.map((a) => `- ${a.path} (${a.size} B)`)
  const block = `\n\n[工作区产物]\n${lines.join('\n')}`
  const base = String(output ?? '')
  return base ? `${base}${block}` : block.trimStart()
}
