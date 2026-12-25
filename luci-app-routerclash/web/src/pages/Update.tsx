import { useCallback, useEffect, useRef, useState } from 'react'
import { CircleArrowUp, Download, Upload } from 'lucide-react'
import { Alert } from '@/components/arc/alert/alert'
import SegmentedControl from '@/components/arc/segmented-control/segmented-control'
import { IconButton } from '@/components/IconButton'
import { app, apiGet, apiPost, apiUpload } from '@/lib/api'
import { t } from '@/lib/i18n'
import styles from './layout.module.css'

type CoreKind = 'Meta' | 'Concord'
type Info = {
  core_type?: string
  coremetacv?: string
  coreconcordcv?: string
  concord_arch?: string
  concord_supported?: boolean
  corever?: string
  release_branch?: string
  opcv?: string
  chnr_mtime?: string
  chnr6_mtime?: string
}
type LatestInfo = {
  corelv?: string
  core_meta_lv?: string
  core_concord_lv?: string
}
type SwitchCoreResp = {
  ok?: boolean
  core_type?: string
  target_core?: string
  status?: 'unchanged' | 'downloading' | 'restarting' | 'switched'
  downloading?: boolean
  restarted?: boolean
}

function formatListTime(raw?: string) {
  if (!raw || raw === 'File Not Exist' || raw === 'Unknown') return t('未安装', 'Not installed')
  return raw
}

function formatCoreVersion(raw?: string) {
  if (!raw || raw === '0') return t('未安装', 'Not installed')
  return raw
}

function formatLatestVersion(raw?: string) {
  if (!raw || raw === 'loading...') return ''
  return raw.split(',')[0]
}

export function Update({ refresh }: { refresh?: () => void }) {
  const [info, setInfo] = useState<Info>({})
  const [latest, setLatest] = useState<LatestInfo>({})
  const [busyCore, setBusyCore] = useState(false)
  const [switchingCore, setSwitchingCore] = useState(false)
  const [pendingCore, setPendingCore] = useState<CoreKind | null>(null)
  const [busyChnr, setBusyChnr] = useState(false)
  const [note, setNote] = useState<{ tone: 'success' | 'danger'; text: string } | null>(null)
  const restore = useRef<HTMLInputElement>(null)

  const load = useCallback(() => {
    apiGet<Info>('update').then(setInfo).catch(() => undefined)
    apiGet<LatestInfo>('last_version').then(setLatest).catch(() => undefined)
  }, [])
  useEffect(load, [load])

  const activeCore: CoreKind = info.core_type === 'Concord' ? 'Concord' : 'Meta'
  const concordSupported = info.concord_supported !== false

  // While downloading a target core before switching, poll until the switch completes.
  useEffect(() => {
    if (!pendingCore) return
    const timer = setInterval(() => {
      apiGet<Info>('update')
        .then(next => {
          setInfo(next)
          if (next.core_type === pendingCore) {
            setPendingCore(null)
            setNote({
              tone: 'success',
              text: t(`${pendingCore} 内核下载校验完成，已自动切换并重启服务`, `${pendingCore} core downloaded and verified. Switched and restarted service.`),
            })
            refresh?.()
          }
        })
        .catch(() => undefined)
    }, 3000)
    return () => clearInterval(timer)
  }, [pendingCore, refresh])

  const switchCore = (next: string) => {
    const target: CoreKind = next === 'Concord' ? 'Concord' : 'Meta'
    if (target === activeCore || switchingCore) return
    setSwitchingCore(true)
    setNote(null)
    apiPost<SwitchCoreResp>('switch_core', { core_type: target })
      .then(res => {
        if (res.downloading || res.status === 'downloading') {
          setPendingCore(target)
          setNote({
            tone: 'success',
            text: t(
              `正在保持当前 ${activeCore} 内核在线下载 ${target}，下载校验通过后将自动切换并重启（失败不会断网），进度见日志`,
              `Downloading ${target} while keeping ${activeCore} online. It will switch and restart only after verification succeeds. See Logs for progress.`,
            ),
          })
          return
        }
        setPendingCore(null)
        setInfo(prev => ({ ...prev, core_type: target }))
        setNote({
          tone: 'success',
          text: res.restarted
            ? t(`已切换内核为 ${target}，正在重启服务生效，进度见日志`, `Switched core to ${target}. Restarting service, see Logs for progress.`)
            : t(`已切换内核为 ${target}，启动服务时将使用该内核`, `Switched core to ${target}. It will be used on next start.`),
        })
        refresh?.()
      })
      .catch(err => setNote({ tone: 'danger', text: (err as Error).message }))
      .finally(() => setSwitchingCore(false))
  }

  const update = () => {
    setBusyCore(true)
    setNote(null)
    apiPost('coreupdate', { core_type: activeCore })
      .then(() => setNote({
        tone: 'success',
        text: t(`已开始更新 ${activeCore} 内核，完成后只重启内核进程，进度见日志`, `${activeCore} core update started. Only the core process restarts. See Logs for progress.`),
      }))
      .catch(err => setNote({ tone: 'danger', text: (err as Error).message }))
      .finally(() => setBusyCore(false))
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

  const current = activeCore === 'Concord' ? formatCoreVersion(info.coreconcordcv) : formatCoreVersion(info.coremetacv)
  const latestVersion = activeCore === 'Concord'
    ? formatLatestVersion(latest.core_concord_lv)
    : formatLatestVersion(latest.core_meta_lv ?? latest.corelv)
  const canDownload = activeCore === 'Meta' || concordSupported
  const otherCore: CoreKind = activeCore === 'Concord' ? 'Meta' : 'Concord'
  const otherInstalled = otherCore === 'Concord' ? formatCoreVersion(info.coreconcordcv) : formatCoreVersion(info.coremetacv)

  return (
    <main className={styles.page}>
      <header className={styles.header}><h1 className={styles.title}>{t('更新与备份', 'Update and backup')}</h1></header>
      {note && <Alert tone={note.tone} title={note.text} />}
      <section className={styles.card}>
        <div className={styles.header}>
          <h2 className={styles.cardTitle}>{t('代理内核', 'Proxy core')}</h2>
          <SegmentedControl
            label={t('选择内核', 'Select core')}
            value={activeCore}
            onValueChange={switchCore}
            options={[
              { value: 'Meta', label: 'Meta (Mihomo)' },
              { value: 'Concord', label: 'Concord (Rust)' },
            ]}
          />
        </div>
        <div className={styles.row}>
          <div className={styles.rowMain}>
            <span className={styles.rowName}>{`${activeCore}: ${current}`}</span>
            <span className={styles.rowMeta}>
              {latestVersion ? t(`最新版本：${latestVersion}`, `Latest: ${latestVersion}`) : t('正在检查最新版本', 'Checking the latest version')}
              {` · ${otherCore}: ${pendingCore === otherCore ? t('下载中…', 'Downloading…') : otherInstalled}`}
            </span>
          </div>
          <IconButton
            label={t(`更新 ${activeCore} 内核`, `Update ${activeCore} core`)}
            icon={<CircleArrowUp />}
            loading={busyCore || !!pendingCore}
            disabled={!canDownload || switchingCore || !!pendingCore}
            onClick={update}
          />
        </div>
        {!concordSupported && (
          <p className={styles.hint}>{t('当前路由器架构不在 Concord 官方预编译范围（仅支持 x86_64 与 aarch64）。如需使用请自行编译后放置到 /etc/routerclash/core/concord，或使用 Meta 内核。', 'Official Concord binaries only support x86_64 and aarch64. Place a self-built binary at /etc/routerclash/core/concord or use Meta.')}</p>
        )}
        {concordSupported && (
          <p className={styles.hint}>{t(`目标架构：${info.concord_arch ?? 'musl'}。切换到未安装的内核时会先保持当前网络下载并校验，完成后自动切换重启；Concord 官方 musl 构建依赖 libstdcpp6（opkg install libstdcpp6 或 apk add libstdcpp6）。`, `Target: ${info.concord_arch ?? 'musl'}. Switching to an uninstalled core downloads and verifies it while keeping the current core online, then restarts automatically. Official Concord musl builds require libstdcpp6.`)}</p>
        )}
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
