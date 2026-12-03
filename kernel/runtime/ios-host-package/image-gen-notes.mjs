export const CANVAS_CONTEXT = 'dsh-image-gen:canvas'
export const CANVAS_CLOSED = 'Image-gen workbench canvas: not connected.'
export const IMAGE_CONTEXT = 'dsh-image-gen:image-defaults'
export const SETTINGS_CONTEXT = 'dsbot-native-image-settings'
export const SETTINGS_NOTE = [
  '在 DS Bot 的「设置 → 智能体生图」可配置默认提供方，并测试连接或选择模型。',
  '用户明确指定提供方时，只用指定提供方。未指定时沿用已配置的默认提供方；不可用时请用户检查设置，不擅自回退到其他服务。',
  '只向生图工具提供用户为本次任务明确选择的图片，使用工具支持的附件引用；不要读取无关文件，也不要把本地路径或外部链接当作附件。',
  '不要在聊天中索取、复述或传送 API 密钥；请用户在设置中填写。',
].join(' ')

const registered = new WeakMap()
const maxDefaultsLength = 16 * 1024
const usableDefaults = (entry) => entry?.name === IMAGE_CONTEXT && typeof entry.text === 'string'
  && entry.text.length <= maxDefaultsLength && entry.text.trim().length > 0

const closedCanvas = (entry) => entry?.name === CANVAS_CONTEXT && typeof entry.text === 'string' && (
  entry.text.trimStart().startsWith(CANVAS_CLOSED)
  || /^\s*Image[- ]gen workbench canvas\s*:\s*(?:closed|disconnected|not (?:connected|open|active))\b/i.test(entry.text)
)

function updateContexts(assembly, contexts) {
  if (contexts.length === assembly.contexts.length && contexts.every((entry, i) => entry === assembly.contexts[i])) {
    return assembly
  }
  try {
    if (Reflect.set(assembly, 'contexts', contexts)) return assembly
  } catch {}
  return { ...assembly, contexts }
}

export function dropClosedCanvas(assembly) {
  if (!Array.isArray(assembly?.contexts)) return assembly
  return updateContexts(assembly, assembly.contexts.filter((entry) => !closedCanvas(entry)))
}

export function addSettingsNote(assembly) {
  if (!Array.isArray(assembly?.contexts)) return assembly
  const eligible = assembly.contexts.some(usableDefaults)
  const contexts = assembly.contexts.filter((entry) => entry?.name !== SETTINGS_CONTEXT)
  if (eligible) {
    const existing = assembly.contexts.at(-1)
    const reusable = existing?.name === SETTINGS_CONTEXT && existing.text === SETTINGS_NOTE
      && existing.interpolate === false && Object.keys(existing).length === 3
    contexts.push(reusable ? existing : { name: SETTINGS_CONTEXT, text: SETTINGS_NOTE, interpolate: false })
  }
  return updateContexts(assembly, contexts)
}

export function installImageGenNotes(ctx) {
  if (registered.has(ctx)) return registered.get(ctx)
  let live = true
  const detach = ctx.on('system-prompt/assemble', async (...args) => {
    const through = args.at(-1)
    const passed = typeof through === 'function' ? await through() : undefined
    const assembly = passed ?? args.find((value) => Array.isArray(value?.contexts))
    return live ? addSettingsNote(dropClosedCanvas(assembly)) : assembly
  })
  const close = () => {
    if (!live) return
    live = false
    registered.delete(ctx)
    if (typeof detach === 'function') detach()
  }
  registered.set(ctx, close)
  return close
}
