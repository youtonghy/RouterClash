import { useCallback, useEffect, useRef, useState } from 'react'
import { CircleArrowUp, Download, Upload } from 'lucide-react'
import { Alert } from '@/components/arc/alert/alert'
import { IconButton } from '@/components/IconButton'
import { app, apiGet, apiPost, apiUpload } from '@/lib/api'
import { t } from '@/lib/i18n'
import styles from './layout.module.css'

type Info = { coremetacv?: string; corever?: string; release_branch?: string; opcv?: string; chnr_mtime?: string; chnr6_mtime?: string }

function formatListTime(raw?: string) {
  if (!raw || raw === 'File Not Exist' || raw === 'Unknown') return t('未安装', 'Not installed')
  return raw
}

export function Update() {
  const [info, setInfo] = useState<Info>({})
  const [latest, setLatest] = useState('')
  const [busyCore, setBusyCore] = useState(false)
  const [busyChnr, setBusyChnr] = useState(false)
  const [note, setNote] = useState<{ tone: 'success' | 'danger'; text: string } | null>(null)
  const restore = useRef<HTMLInputElement>(null)
  const load = useCallback(() => {
    apiGet<Info>('update').then(setInfo).catch(() => undefined)
    apiGet<{ corelv?: string }>('last_version').then(data => setLatest((data.corelv ?? '').split(',')[0])).catch(() => undefined)
  }, [])
  useEffect(load, [load])

  const update = () => {
    setBusyCore(true)
    setNote(null)
    apiPost('coreupdate').then(() => setNote({ tone: 'success', text: t('已开始更新内核，完成后只重启内核进程，进度见日志', 'Core update started. Only the core process restarts. See Logs for progress.') }))
      .catch(err => setNote({ tone: 'danger', text: (err as Error).message })).finally(() => setBusyCore(false))
  }

  const updateChnroute = () => {
    setBusyChnr(true)
    setNote(null)
    apiPost('chnroute_update').then(() => setNote({ tone: 'success', text: t('已开始更新中国大陆 IP 列表，进度见日志', 'China IP list update started. See Logs for progress.') }))
      .catch(err => setNote({ tone: 'danger', text: (err as Error).message })).finally(() => setBusyChnr(false))
  }

  const onRestore = (file?: File) => {
    if (!file) return
    const form = new FormData()
    form.append('backup_file', file, file.name)
    apiUpload('restore_backup', form).then(() => setNote({ tone: 'success', text: t('已恢复备份', 'Backup restored') })).catch(err => setNote({ tone: 'danger', text: (err as Error).message }))
  }

  const current = info.coremetacv || t('未安装', 'Not installed')
  return (
    <main className={styles.page}>
      <header className={styles.header}><h1 className={styles.title}>{t('更新与备份', 'Update and backup')}</h1></header>
      {note && <Alert tone={note.tone} title={note.text} />}
      <section className={styles.card}>
        <h2 className={styles.cardTitle}>{t('Meta 内核', 'Meta core')}</h2>
        <div className={styles.row}>
          <div className={styles.rowMain}>
            <span className={styles.rowName}>{current}</span>
            <span className={styles.rowMeta}>{latest ? t(`最新版本：${latest}`, `Latest: ${latest}`) : t('正在检查最新版本', 'Checking the latest version')}</span>
          </div>
          <IconButton label={t('更新内核', 'Update core')} icon={<CircleArrowUp />} loading={busyCore} onClick={update} />
        </div>
        <p className={styles.hint}>{t(`插件版本 ${info.opcv ?? app.version}。这是个人精简版，插件本身不再在线更新。`, `Plugin ${info.opcv ?? app.version}. This is a personal build without online plugin updates.`)}</p>
      </section>
      <section className={styles.card}>
        <h2 className={styles.cardTitle}>{t('中国大陆 IP 列表', 'Mainland China IP list')}</h2>
        <div className={styles.row}>
          <div className={styles.rowMain}>
            <span className={styles.rowName}>{t(`IPv4：${formatListTime(info.chnr_mtime)}`, `IPv4: ${formatListTime(info.chnr_mtime)}`)}</span>
            <span className={styles.rowMeta}>{t(`IPv6：${formatListTime(info.chnr6_mtime)}`, `IPv6: ${formatListTime(info.chnr6_mtime)}`)}</span>
          </div>
          <IconButton label={t('更新列表', 'Update list')} icon={<CircleArrowUp />} loading={busyChnr} onClick={updateChnroute} />
        </div>
        <p className={styles.hint}>{t('用于“绕过指定区域 IP”直连转发与 QUIC 拦截，列表有变动时会自动重启生效。', 'Used by China IP Route direct forwarding and QUIC blocking. Restarts automatically when lists change.')}</p>
      </section>
      <section className={styles.card}>
        <h2 className={styles.cardTitle}>{t('备份', 'Backup')}</h2>
        <div className={styles.actions}>
          <input ref={restore} type="file" accept=".gz,.tgz" hidden onChange={event => { onRestore(event.target.files?.[0]); event.target.value = '' }} />
          <IconButton variant="secondary" label={t('下载备份', 'Download backup')} icon={<Download />} onClick={() => { location.href = `${app.base}/backup_ex_core` }} />
          <IconButton variant="secondary" label={t('恢复备份', 'Restore backup')} icon={<Upload />} onClick={() => restore.current?.click()} />
        </div>
        <p className={styles.hint}>{t('备份不包含内核文件。', 'The backup does not include the core binary.')}</p>
      </section>
    </main>
  )
}
