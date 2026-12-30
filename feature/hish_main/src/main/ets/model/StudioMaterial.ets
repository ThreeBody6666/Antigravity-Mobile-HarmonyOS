import uiMaterial from '@ohos.arkui.uiMaterial';

export interface StudioMaterialState {
  immersive: boolean;
  material: uiMaterial.ImmersiveMaterial | undefined;
}

let cached: StudioMaterialState | undefined = undefined;

// API 26 沉浸光感：先问系统是否支持、用户是否在系统设置里关掉，再决定用不用。
export function studioMaterial(): StudioMaterialState {
  if (cached) {
    return cached;
  }
  let supported = false;
  try {
    supported = uiMaterial.isImmersiveMaterialSupported() &&
      uiMaterial.getMaterialInfo().state !== uiMaterial.MaterialState.DISABLE;
  } catch (_error) {
    supported = false;
  }
  let material: uiMaterial.ImmersiveMaterial | undefined = undefined;
  if (supported) {
    try {
      material = new uiMaterial.ImmersiveMaterial({
        style: uiMaterial.ImmersiveStyle.REGULAR,
        applyShadow: true,
        interactive: true
      });
    } catch (_error) {
      material = undefined;
    }
  }
  cached = { immersive: supported && material !== undefined, material: material };
  return cached;
}
