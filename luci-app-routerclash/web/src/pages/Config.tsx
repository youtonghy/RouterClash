import { useCallback, useEffect, useRef, useState } from 'react'
import { ArrowLeft, ArrowRightLeft, Download, Link, Pencil, RefreshCw, Save, TextCursorInput, Trash2, Upload } from 'lucide-react'
import { Alert } from '@/components/arc/alert/alert'
import { Badge } from '@/components/arc/badge/badge'
import { Button } from '@/components/arc/button/button'
import { Dialog, DialogContent } from '@/components/arc/dialog/dialog'
import { EmptyState } from '@/components/arc/empty-state/empty-state'
import { Input } from '@/components/arc/input/input'
import { Skeleton } from '@/components/arc/skeleton/skeleton'
import { IconButton, IconConfirm } from '@/components/IconButton'
import { apiGet, apiPost, apiUpload, bytes, type ConfigFile } from '@/lib/api'
import { Editor } from '@/lib/Editor'
import { t } from '@/lib/i18n'
import styles from './layout.module.css'

type Listing = { config_files: ConfigFile[]; current_config: string }
type Note = { tone: 'success' | 'danger'; text: string } | null
type Reply = { status?: string; message?: string }

const CONFIG_DIR = '/etc/routerclash/config/'
/** The names the router accepts for config files: letters, digits, dot, underscore and dash. */
const SAFE_NAME = /^[A-Za-z0-9_-][A-Za-z0-9._-]*$/
const stem = (name: string) => name.replace(/\.ya?ml$/, '')

/** These routes answer HTTP 200 with a status field, so a failure has to be read from the body. */
async function checked(work: Promise<unknown>) {
  const reply = await work as Reply | string
  if (typeof reply === 'object' && reply?.status === 'error') throw new Error(reply.message || 'Request failed')
  return reply
}

function download(name: string, content: string) {
  const url = URL.createObjectURL(new Blob([content], { type: 'text/yaml;charset=utf-8' }))
  const link = document.createElement('a')
  link.href = url
  link.download = name
  link.click()
  URL.revokeObjectURL(url)
}

export function Config() {
  const [list, setList] = useState<Listing | null>(null)
  const [note, setNote] = useState<Note>(null)
  const [editing, setEditing] = useState<{ path: string; name: string; content: string } | null>(null)
  const [saving, setSaving] = useState(false)
  const [adding, setAdding] = useState(false)
  const [importing, setImporting] = useState(false)
  const [sub, setSub] = useState({ name: '', address: '' })
  const [renaming, setRenaming] = useState<{ file: ConfigFile; name: string } | null>(null)
  const [busy, setBusy] = useState(false)
  const upload = useRef<HTMLInputElement>(null)

  const fail = (err: unknown) => setNote({ tone: 'danger', text: (err as Error).message })
  const load = useCallback(() => {
    apiGet<Listing>('config_file_list').then(setList).catch(fail)
  }, [])
  useEffect(load, [load])

  const open = (file: ConfigFile) => {
    setNote(null)
    apiGet<string>('config_file_read', { config_file: file.path })
      .then(content => setEditing({ path: file.path, name: file.name, content: typeof content === 'string' ? content : JSON.stringify(content) }))
      .catch(fail)
  }

  const save = async () => {
    if (!editing) return
    setSaving(true)
    try {
      const form = new FormData()
      form.append('content', new Blob([editing.content.replace(/\r\n?/g, '\n')], { type: 'text/plain' }), editing.name)
      await apiUpload('config_file_save', form, { config_file: editing.path })
      setNote({ tone: 'success', text: t('已保存，重启后生效', 'Saved. Restart to apply.') })
    } catch (err) {
      fail(err)
    } finally {
      setSaving(false)
    }
  }

  const action = (work: Promise<unknown>, done: string) => {
    setNote(null)
    return checked(work).then(() => {
      setNote({ tone: 'success', text: done })
      load()
    }).catch(fail)
  }

  const onUpload = (file?: File) => {
    if (!file) return
    const form = new FormData()
    form.append('config_file', file, file.name)
    action(apiUpload('upload_config', form), t('已上传', 'Uploaded'))
  }

  const names = new Set(list?.config_files.map(file => stem(file.name)))
  const subName = sub.name.trim()
  const subError = subName && !SAFE_NAME.test(subName)
    ? t('只能使用字母、数字、点、下划线和短横线', 'Use letters, digits, dots, underscores and dashes only')
    : names.has(subName) ? t('已有同名配置，导入会覆盖它', 'A config with this name exists and will be replaced') : undefined

  // Saves the URL as a subscription, then downloads it right away so the file shows up in the list.
  const importUrl = async () => {
    setImporting(true)
    setNote(null)
    try {
      await checked(apiPost('add_subscription', { name: subName, address: sub.address.trim(), sub_convert: '0' }))
      await checked(apiPost('update_config', { filename: `${CONFIG_DIR}${subName}.yaml`, no_restart: '1' }))
      setAdding(false)
      setSub({ name: '', address: '' })
      setNote({ tone: 'success', text: t(`已导入 ${subName}.yaml`, `Imported ${subName}.yaml`) })
    } catch (err) {
      setAdding(false)
      setNote({ tone: 'danger', text: t(`下载失败，订阅已保存，可稍后点更新重试。${(err as Error).message}`, `Download failed. The subscription is saved, so you can update it later. ${(err as Error).message}`) })
    } finally {
      setImporting(false)
      load()
    }
  }

  const renameName = renaming?.name.trim() ?? ''
  const renameError = renaming && renameName && !SAFE_NAME.test(renameName)
    ? t('只能使用字母、数字、点、下划线和短横线', 'Use letters, digits, dots, underscores and dashes only')
    : renaming && renameName !== stem(renaming.file.name) && names.has(renameName) ? t('已有同名配置', 'A config with this name exists') : undefined
  const rename = async () => {
    if (!renaming) return
    setBusy(true)
    await action(apiPost('rename_file', { file_name: renaming.file.name, new_file_name: `${renameName}${renaming.file.name.match(/\.ya?ml$/)?.[0] ?? '.yaml'}` }), t('已重命名', 'Renamed'))
    setBusy(false)
    setRenaming(null)
  }

  const saveAs = (file: ConfigFile) => {
    apiGet<string>('config_file_read', { config_file: file.path })
      .then(content => download(file.name, typeof content === 'string' ? content : JSON.stringify(content)))
      .catch(fail)
  }

  // Left to throw, so the confirm button shows the failure itself.
  const remove = (file: ConfigFile) => checked(apiPost('config_file_delete', { file_name: file.name })).then(() => {
    setNote({ tone: 'success', text: t(`已删除 ${file.name}`, `Deleted ${file.name}`) })
    load()
  })

  if (editing) {
    return (
      <main className={styles.page}>
        <header className={styles.header}>
          <h1 className={styles.title}>{editing.name}</h1>
          <div className={styles.tools}>
            <IconButton variant="secondary" label={t('返回', 'Back')} icon={<ArrowLeft />} onClick={() => setEditing(null)} />
            <IconButton label={t('保存', 'Save')} icon={<Save />} loading={saving} onClick={save} />
          </div>
        </header>
        {note && <Alert tone={note.tone} title={note.text} />}
        <div className={styles.editor}><Editor key={editing.path} label={editing.name} value={editing.content} onChange={content => setEditing(current => current && { ...current, content })} /></div>
      </main>
    )
  }

  return (
    <main className={styles.page}>
      <header className={styles.header}>
        <h1 className={styles.title}>{t('配置文件', 'Config files')}</h1>
        <div className={styles.tools}>
          <input ref={upload} type="file" accept=".yaml,.yml" hidden onChange={event => { onUpload(event.target.files?.[0]); event.target.value = '' }} />
          <IconButton variant="secondary" label={t('从 URL 导入', 'Import from URL')} icon={<Link />} onClick={() => setAdding(true)} />
          <IconButton label={t('上传配置', 'Upload config')} icon={<Upload />} onClick={() => upload.current?.click()} />
        </div>
      </header>
      {note && <Alert tone={note.tone} title={note.text} />}
      <section className={styles.card} aria-busy={!list}>
        {!list ? <Skeleton lines={5} /> : list.config_files.length === 0
          ? <EmptyState title={t('还没有配置文件', 'No config files yet')} description={t('上传一个 YAML 配置或从 URL 导入。', 'Upload a YAML config or import one from a URL.')} />
          : list.config_files.map(file => {
              const current = file.path === list.current_config
              return (
                <div key={file.path} className={styles.row}>
                  <div className={styles.rowMain}>
                    <span className={styles.rowName}>{file.name}</span>
                    <span className={styles.rowMeta}>{bytes(file.size)} · {new Date(file.mtime * 1000).toLocaleString()}</span>
                  </div>
                  <div className={styles.actions}>
                    {current && <Badge tone="success" dot>{t('使用中', 'In use')}</Badge>}
                    {file.subscription && <Badge>{t('订阅', 'Subscription')}</Badge>}
                    <IconButton size="sm" variant="secondary" label={t('编辑', 'Edit')} icon={<Pencil />} onClick={() => open(file)} />
                    {!current && <IconButton size="sm" variant="secondary" label={t('切换', 'Use')} icon={<ArrowRightLeft />} onClick={() => action(apiPost('switch_config', { config_file: file.path }), t('已切换，正在重启', 'Switched. Restarting.'))} />}
                    {file.subscription && <IconButton size="sm" variant="ghost" label={t('从订阅更新', 'Update from subscription')} icon={<RefreshCw />} onClick={() => action(apiPost('update_config', { filename: file.path }), t('已更新', 'Updated'))} />}
                    <IconButton size="sm" variant="ghost" label={t('下载', 'Download')} icon={<Download />} onClick={() => saveAs(file)} />
                    <IconButton size="sm" variant="ghost" label={t('重命名', 'Rename')} icon={<TextCursorInput />} onClick={() => setRenaming({ file, name: stem(file.name) })} />
                    {!current && (
                      <IconConfirm
                        label={t('删除', 'Delete')}
                        icon={<Trash2 />}
                        prompt={file.subscription ? t(`删除 ${file.name} 及其订阅？`, `Delete ${file.name} and its subscription?`) : t(`删除 ${file.name}？`, `Delete ${file.name}?`)}
                        confirmLabel={t('删除', 'Delete')}
                        cancelLabel={t('取消', 'Cancel')}
                        pendingLabel={t('正在删除', 'Deleting')}
                        doneLabel={t('已删除', 'Deleted')}
                        errorLabel={t('删除失败', 'Could not delete')}
                        retryLabel={t('重试', 'Retry')}
                        onConfirm={() => remove(file)}
                      />
                    )}
                  </div>
                </div>
              )
            })}
      </section>

      <Dialog open={adding} onOpenChange={value => { if (!importing) setAdding(value) }}>
        <DialogContent title={t('从 URL 导入', 'Import from URL')} description={t('下载完整的 YAML 配置，并保存为订阅，之后可一键更新。', 'Downloads a complete YAML config and keeps the URL as a subscription, so you can update it later.')}>
          <form className={styles.field} onSubmit={event => { event.preventDefault(); importUrl() }}>
            <Input label={t('名称', 'Name')} description={t('保存为 名称.yaml', 'Saved as name.yaml')} error={subError} value={sub.name} onChange={event => setSub(s => ({ ...s, name: event.target.value }))} />
            <Input label={t('地址', 'URL')} type="url" placeholder="https://" value={sub.address} onChange={event => setSub(s => ({ ...s, address: event.target.value }))} />
            <div className={styles.actions}>
              <Button type="button" variant="secondary" disabled={importing} onClick={() => setAdding(false)}>{t('取消', 'Cancel')}</Button>
              <Button type="submit" loading={importing} disabled={!subName || !SAFE_NAME.test(subName) || !/^https?:\/\/\S+$/.test(sub.address.trim())}>{t('导入', 'Import')}</Button>
            </div>
          </form>
        </DialogContent>
      </Dialog>

      <Dialog open={!!renaming} onOpenChange={value => { if (!value && !busy) setRenaming(null) }}>
        <DialogContent title={t('重命名', 'Rename')} description={renaming?.file.subscription ? t('订阅会跟着改名。', 'The subscription is renamed with it.') : undefined}>
          <form className={styles.field} onSubmit={event => { event.preventDefault(); rename() }}>
            <Input label={t('新名称', 'New name')} error={renameError} value={renaming?.name ?? ''} onChange={event => setRenaming(current => current && { ...current, name: event.target.value })} autoFocus />
            <div className={styles.actions}>
              <Button type="button" variant="secondary" disabled={busy} onClick={() => setRenaming(null)}>{t('取消', 'Cancel')}</Button>
              <Button type="submit" loading={busy} disabled={!renameName || !!renameError || renameName === stem(renaming?.file.name ?? '')}>{t('重命名', 'Rename')}</Button>
            </div>
          </form>
        </DialogContent>
      </Dialog>
    </main>
  )
}
