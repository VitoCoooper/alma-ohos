import { picker, fileIo as fs, fileUri } from '@kit.CoreFileKit'
import { util } from '@kit.ArkTS'
import { camera, cameraPicker } from '@kit.CameraKit'
import { common } from '@kit.AbilityKit'
import { photoAccessHelper } from '@kit.MediaLibraryKit'
import { Part } from './Protocol'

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
