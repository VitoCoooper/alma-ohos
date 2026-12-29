import { picker, fileIo as fs, fileUri } from '@kit.CoreFileKit'
import { util } from '@kit.ArkTS'
import { camera, cameraPicker } from '@kit.CameraKit'
import { common, wantConstant } from '@kit.AbilityKit'
import { photoAccessHelper } from '@kit.MediaLibraryKit'
import { Backend, MAX_DOWNLOAD } from './Backend'
import { Part, downloadRoute } from './Protocol'

const types: Record<string, string> = {
  'png': 'image/png', 'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'webp': 'image/webp', 'gif': 'image/gif',
  'heic': 'image/heic', 'heif': 'image/heif', 'mov': 'video/quicktime', 'm4v': 'video/mp4',
  'pdf': 'application/pdf', 'txt': 'text/plain', 'md': 'text/markdown', 'csv': 'text/csv',
  'json': 'application/json', 'mp3': 'audio/mpeg', 'mp4': 'video/mp4', 'zip': 'application/zip',
  'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'
}

export async function pickFile(source: string, context: common.UIAbilityContext): Promise<Part | undefined> {
  if (source === '拍照') {
    const path = context.cacheDir + '/photo-' + Date.now() + '.jpg'
    const file = await fs.open(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE)
    try {
      await fs.close(file)
      const result = await cameraPicker.pick(context, [cameraPicker.PickerMediaType.PHOTO], {
        cameraPosition: camera.CameraPosition.CAMERA_POSITION_BACK, saveUri: fileUri.getUriFromPath(path)
      })
      if (result.resultCode !== 0) return undefined
      return await readAttachment(path, 'photo.jpg')
    } finally {
      await fs.unlink(path)
    }
  }
  const paths = source === '照片和视频' ?
    (await new photoAccessHelper.PhotoViewPicker().select({
      MIMEType: photoAccessHelper.PhotoViewMIMETypes.IMAGE_VIDEO_TYPE, maxSelectNumber: 1
    })).photoUris : await new picker.DocumentViewPicker().select({ maxSelectNumber: 1 })
  if (!paths.length) return undefined
  return readAttachment(paths[0], new fileUri.FileUri(paths[0]).name)
}

async function readAttachment(path: string, filename: string): Promise<Part> {
  const mediaType = types[filename.slice(filename.lastIndexOf('.') + 1).toLowerCase()] || 'application/octet-stream'
  const file = await fs.open(path, fs.OpenMode.READ_ONLY)
  try {
    const size = (await fs.stat(file.fd)).size
    if (size > 20 * 1024 * 1024) throw Error('limit')
    const data = new ArrayBuffer(size)
    if (!size || await fs.read(file.fd, data) !== size) throw Error('read')
    const base64 = await new util.Base64Helper().encodeToString(new Uint8Array(data))
    return { type: 'file', filename, mediaType, url: 'data:' + mediaType + ';base64,' + base64 }
  } finally {
    await fs.close(file)
  }
}

@Component
export struct SaveFile {
  api?: Backend
  @Prop file: Part
  route?: () => string
  @State private saving: boolean = false

  private async content(): Promise<Uint8Array> {
    const url = this.file.url ?? ''
    if (url.startsWith('data:')) {
      const header = /^data:[\w.+-]+\/[\w.+-]+;base64,/i.exec(url)
      if (!header) throw Error('format')
      const data = url.slice(header[0].length)
      if (data.length > 4 * Math.ceil(MAX_DOWNLOAD / 3)) throw Error('limit')
      return new util.Base64Helper().decode(data)
    }
    const route = this.route?.() ?? downloadRoute(url)
    if (!route || !this.api) throw Error('source')
    return this.api.download(route)
  }

  private async openSaved(context: common.UIAbilityContext, uri: string, name: string): Promise<void> {
    // 系统保存面板的文档 URI 无法直接转授权给预览应用。
    const dir = context.cacheDir + '/preview-' + Date.now()
    await fs.mkdir(dir)
    const path = dir + '/' + name
    const source = await fs.open(uri, fs.OpenMode.READ_ONLY)
    try {
      await fs.copyFile(source.fd, path)
    } finally {
      await fs.close(source)
    }
    await context.startAbility({ action: 'ohos.want.action.viewData', uri: fileUri.getUriFromPath(path),
      type: types[name.split('.').pop()?.toLowerCase() ?? ''] || 'application/octet-stream',
      flags: wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION })
  }

  private async save(): Promise<void> {
    if (this.saving) return
    this.saving = true
    const ui = this.getUIContext()
    const context = ui.getHostContext() as common.UIAbilityContext
    const name = (this.file.filename || '文件').replace(/[\\/:*?"<>|\x00-\x1f]/g, '_').replace(/^\.+$/, '文件')
    try {
      const data = await this.content()
      if (data.length > MAX_DOWNLOAD) throw Error('limit')
      if (!data.length) throw Error('empty')
      const paths = await new picker.DocumentViewPicker(context).save({ newFileNames: [name] })
      if (!paths.length) return
      const uri = paths[0]
      const file = await fs.open(uri, fs.OpenMode.WRITE_ONLY)
      let empty = false
      try {
        empty = (await fs.stat(file.fd)).size === 0
        if (!empty) throw Error('exists')
        if (await fs.write(file.fd, data.buffer) !== data.length) throw Error('write')
      } catch (error) {
        if (empty) await fs.unlink(uri)
        throw error as Error
      } finally {
        await fs.close(file)
      }
      ui.showAlertDialog({
        title: '文件已保存', message: new fileUri.FileUri(uri).name,
        primaryButton: { value: '完成', fontColor: $r('app.color.ink'), action: () => {} },
        secondaryButton: { value: '打开', fontColor: $r('app.color.ink'), action: () => {
          this.openSaved(context, uri, name)
            .catch(() => ui.getPromptAction().showToast({ message: '无法打开文件，请在系统文件中查看' }))
        } }
      })
    } catch (error) {
      const reason = (error as Error).message
      ui.getPromptAction().showToast({ message: reason === 'limit' ? '文件不能超过 20 MB' :
        reason === 'exists' ? '文件已存在，请更换文件名' : '保存失败，请检查连接或文件是否可用' })
    } finally {
      this.saving = false
    }
  }

  build() {
    Button() {
      if (this.saving) {
        LoadingProgress().width(20).height(20).color($r('app.color.muted'))
      } else {
        Image($r('app.media.ic_download')).width(20).height(20)
      }
    }.width(48).height(48).padding(0).backgroundColor(Color.Transparent)
      .accessibilityText((this.saving ? '保存中' : '保存') + (this.file.filename ?? '文件'))
      .enabled(!this.saving).onClick(() => this.save())
  }
}
