import { asset } from '@kit.AssetStoreKit'
import { BusinessError } from '@kit.BasicServicesKit'
import util from '@ohos.util'
import { PairingOffer } from './Protocol'
const alias = util.TextEncoder.create().encodeInto('alma-connect-v1')

export async function saveHost(offer: PairingOffer): Promise<void> {
  const values: asset.AssetMap = new Map()
  values.set(asset.Tag.ALIAS, alias)
  values.set(asset.Tag.SECRET, util.TextEncoder.create().encodeInto(JSON.stringify(offer)))
  values.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE)
  await asset.add(values)
}

export async function loadHost(): Promise<PairingOffer | undefined> {
  const query: asset.AssetMap = new Map()
  query.set(asset.Tag.ALIAS, alias)
  query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL)
  try {
    const rows = await asset.query(query)
    const secret = rows[0]?.get(asset.Tag.SECRET)
    if (secret instanceof Uint8Array) {
      const offer = JSON.parse(util.TextDecoder.create('utf-8').decodeToString(secret)) as PairingOffer
      const revision = rows[0].get(asset.Tag.UPDATE_TIME)
      if (!offer.pairedAt && revision instanceof Uint8Array) offer.assetRevision = revision.join('-')
      return offer
    }
  } catch (error) {
    if ((error as BusinessError).code !== asset.ErrorCode.NOT_FOUND) throw error as Error
  }
  return undefined
}

export async function forgetHost(): Promise<void> {
  const query: asset.AssetMap = new Map()
  query.set(asset.Tag.ALIAS, alias)
  try {
    await asset.remove(query)
  } catch (error) {
    if ((error as BusinessError).code !== asset.ErrorCode.NOT_FOUND) throw error as Error
  }
}
