import util from '@ohos.util';
import { buffer } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { SerialConsole } from '../lib/SerialConsole';
import { LOCAL_ACP_ASSET, LOCAL_ACP_MOUNT } from '../lib/LocalAcpPaths';
import { webview } from '@kit.ArkWeb';
import { pasteboard, deviceInfo } from '@kit.BasicServicesKit'
import appOption, { CursorShape, savePreference, UserFont, UserFontData, normalizeTerminalColor, terminalColorIsLight } from '../model/appOption';
import { common } from '@kit.AbilityKit';
import { SymbolGlyphModifier } from '@kit.ArkUI';
import stringToArrayBuffer from '../lib/stringToArrayBuffer';
import fileToDataUrl from '../lib/fileToDataUrl';
import { ImmersiveButtonModifier, ImmersiveToggleModifier } from '../lib/immersiveButton';
import {
  applyVirtualKeyModifiers,
  FunctionKeySequences,
  getVirtualKeyMetrics,
  NormalKeySequences,
  VirtualKeyMetrics
} from '../lib/terminalVirtualKeys';

const DOMAIN = 0x0000;

@Component
export default struct WebTerminal {
  @Require virtKeyEnabled: boolean = true
  @State ctrlPressed: boolean = false
  @State shiftPressed: boolean = false
  @State fnPressed: boolean = false
  @State private keyMetrics: VirtualKeyMetrics = getVirtualKeyMetrics(360)
  private terminalWidth: number = 360
  @Watch('onFontSizeChanged') @StorageProp(appOption.terminalFontSize) fontSize: number | null = null
  @Watch('onFontFamilyChanged') @StorageProp(appOption.terminalFontFamily) fontFamily: string = 'Default'
  @Watch('onCursorShapeChanged') @StorageProp(appOption.terminalCursorShape) cursorShape: CursorShape | null = null
  @Watch('onCursorBlinkChanged') @StorageProp(appOption.terminalCursorBlink) cursorBlink: boolean | null = null
  @Watch('saveShowVirtKey') @StorageProp(appOption.showVirtKey) showVirtKey: boolean = true
  @StorageProp(appOption.vncEnabled) vncEnabled: boolean = false
  @StorageProp('agSerialBootstrapBusy') serialBootstrapBusy: boolean = false
  @Watch('onLigaturesChanged') @StorageProp(appOption.terminalLigatures) termLigatures: boolean = false
  @Watch('onItalicChanged') @StorageProp(appOption.terminalItalic) termItalic: boolean = true
  @Watch('onBgColorChanged') @StorageProp(appOption.terminalBackgroundColor) termBgColor: string = '#000000'
  @Watch('onBgImageChanged') @StorageProp(appOption.terminalBackgroundImage) termBgImage: string = ''
  @Watch('onBgBlurChanged') @StorageProp(appOption.terminalBackgroundBlur) termBgBlur: number = 0
  @Watch('onUserFontsChanged') @StorageProp(appOption.terminalUserFonts) termUserFonts: UserFont[] = []
  webviewController: WebviewController = new webview.WebviewController()
  utf8Decoder = util.TextDecoder.create('utf-8', { ignoreBOM: true })
  resizeTimeout?: number = undefined
  applicationMode: boolean = false
  immersiveButton: ImmersiveButtonModifier = new ImmersiveButtonModifier()
  immersiveToggle: ImmersiveToggleModifier = new ImmersiveToggleModifier()
  private unsubscribeSerial: (() => void) | undefined = undefined
  private serialLoadEpoch: number = 0

  aboutToDisappear(): void {
    this.serialLoadEpoch++
    if (this.unsubscribeSerial) this.unsubscribeSerial()
    this.unsubscribeSerial = undefined
    if (this.resizeTimeout !== undefined) clearTimeout(this.resizeTimeout)
    if (this.flushTimeoutID !== undefined) clearTimeout(this.flushTimeoutID)
    this.resizeTimeout = undefined
    this.flushTimeoutID = undefined
    this.pendingChunks = []
  }

  @Builder
  contextMenu(webController: WebviewController) {
    Flex({
      direction: FlexDirection.Column
    }) {
      MenuItem({ content: $r('app.string.copy_text') })
        .width('100%')
        .onClick(async () => {
          const selection = await webController.runJavaScript('exports.copy()')
          if (selection !== '""') {
            let text: string = JSON.parse(selection);
            const board = pasteboard.getSystemPasteboard()
            const pasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text)
            board.setData(pasteData)
          }
        })
      PasteButton({ text: PasteDescription.PASTE, buttonType: ButtonType.Normal })
        .onClick(async (event: ClickEvent, result: PasteButtonOnClickResult) => {
          if (PasteButtonOnClickResult.SUCCESS === result) {
            if (SerialConsole.isInputBusy()) return
            const inputEpoch = SerialConsole.inputEpoch()
            const loadEpoch = this.serialLoadEpoch
            let board = pasteboard.getSystemPasteboard();
            const data = await board.getData()
            if (loadEpoch !== this.serialLoadEpoch || !SerialConsole.acceptsInput(inputEpoch)) return
            const text = data.getPrimaryText()
            // 直接发送一次 UTF-8 文本，避免跨 Web 异步回调在解锁后重放粘贴。
            this.sendInput(text, inputEpoch)
          }
        })
        .fontColor(Color.White)
        .backgroundColor('#1A292B2E')
        .align(Alignment.Start)
        .padding({ left: 12, right: 12 })
        .width('100%')
      MenuItem({ content: $r('app.string.menu_clear_screen') })
        .width('100%')
        .onClick(() => {
          webController.runJavaScript('exports.clearScreen()')
        })
    }
    .width('160vp')
  }

  /**
   * @param appCode code used in application mode
   */
  @Builder
  buildVKey(name: string, value: string, appCode?: string) {
    Button(name, { buttonStyle: ButtonStyleMode.TEXTUAL })
      .height(this.keyMetrics.height)
      .width(this.keyMetrics.width)
      .borderRadius(this.keyMetrics.radius)
      .fontSize(this.keyMetrics.fontSize)
      .fontColor($r('app.color.ag_ink'))
      .margin(this.keyMetrics.margin)
      .padding({ left: this.keyMetrics.padding, right: this.keyMetrics.padding })
      .attributeModifier(this.immersiveButton)
      .onClick(() => {
        if (this.applicationMode && appCode) {
          this.sendInput(appCode);
        } else {
          this.sendInput(value)
        }
      })
  }

  @Builder
  toggleCtrlKey(name: string, action: () => void) {
    Toggle({ type: ToggleType.Button, isOn: this.ctrlPressed }) {
      Text(name).fontSize(this.keyMetrics.fontSize).fontWeight(FontWeight.Medium).fontColor(Color.White)
        .width('100%').margin(0).maxLines(1).textAlign(TextAlign.Center)
    }
    .height(this.keyMetrics.height)
    .width(this.keyMetrics.width)
    .borderRadius(this.keyMetrics.radius)
    .margin(this.keyMetrics.margin)
    .padding({ left: this.keyMetrics.padding, right: this.keyMetrics.padding })
    .backgroundColor($r('sys.color.black'))
    .selectedColor($r('sys.color.interactive_active'))
    .attributeModifier(this.immersiveToggle)
    .onClick(() => action())
  }

  @Builder
  toggleShiftKey(name: string, action: () => void) {
    Toggle({ type: ToggleType.Button, isOn: this.shiftPressed }) {
      Text(name).fontSize(this.keyMetrics.fontSize).fontWeight(FontWeight.Medium).fontColor(Color.White)
        .width('100%').margin(0).maxLines(1).textAlign(TextAlign.Center)
    }
    .height(this.keyMetrics.height)
    .width(this.keyMetrics.width)
    .borderRadius(this.keyMetrics.radius)
    .margin(this.keyMetrics.margin)
    .padding({ left: this.keyMetrics.padding, right: this.keyMetrics.padding })
    .backgroundColor($r('sys.color.black'))
    .selectedColor($r('sys.color.interactive_active'))
    .attributeModifier(this.immersiveToggle)
    .onClick(() => action())
  }

  @Builder
  toggleFnKey(name: string, action: () => void) {
    Toggle({ type: ToggleType.Button, isOn: this.fnPressed }) {
      Text(name).fontSize(this.keyMetrics.fontSize).fontWeight(FontWeight.Medium).fontColor(Color.White)
        .width('100%').margin(0).maxLines(1).textAlign(TextAlign.Center)
    }
    .height(this.keyMetrics.height)
    .width(this.keyMetrics.width)
    .borderRadius(this.keyMetrics.radius)
    .margin(this.keyMetrics.margin)
    .padding({ left: this.keyMetrics.padding, right: this.keyMetrics.padding })
    .backgroundColor($r('sys.color.black'))
    .selectedColor($r('sys.color.interactive_active'))
    .attributeModifier(this.immersiveToggle)
    .onClick(() => action())
  }

  @Builder
  settingsButton() {
    Button({ buttonStyle: ButtonStyleMode.TEXTUAL }) {
      Image($r('app.media.gearshape')).width(Math.min(16, this.keyMetrics.actionWidth)).height(Math.min(16, this.keyMetrics.actionWidth)).padding(0).fillColor($r('app.color.ag_ink'))
    }
    .height(this.keyMetrics.height)
    .width(this.keyMetrics.actionWidth)
    .borderRadius(this.keyMetrics.radius)
    .margin(this.keyMetrics.margin)
    .padding(0)
    .attributeModifier(this.immersiveButton)
    .bindMenu(this.settingsButtonOptions())
  }

  private settingsButtonOptions(): MenuElement[] {
    const vncOptions: MenuElement[] = this.vncEnabled ? [{
      value: $r('app.string.vnc_console_title'),
      symbolIcon: new SymbolGlyphModifier($r('sys.symbol.display')).fontSize($r('sys.float.Title_S')),
      action: () => {
        const vncEnabled = AppStorage.get<boolean>(appOption.vncEnabled)!!
        if (vncEnabled) {
          this.getUIContext().getRouter().pushUrl({
            url: 'pages/VncPage'
          });
        } else {
          this.getUIContext().getPromptAction().showToast({ message: $r('app.string.vnc_service_not_started') });
        }
      }
    }] : []
    const regularOptions: MenuElement[] = [{
      value: $r('app.string.menu_emulator_management'),
      symbolIcon: new SymbolGlyphModifier($r('sys.symbol.more')).fontSize($r('sys.float.Title_S')),
      action: () => this.getUIContext().getRouter().pushUrl({ url: 'pages/EmulatorManagementPage' })
    }, {
      value: $r('app.string.menu_shared_folder'),
      symbolIcon: new SymbolGlyphModifier($r('sys.symbol.folder')).fontSize($r('sys.float.Title_S')),
      action: () => this.getUIContext().getRouter().pushUrl({ url: 'pages/SharedFolderPage' })
    }, {
      value: $r('app.string.menu_settings'),
      symbolIcon: new SymbolGlyphModifier($r('sys.symbol.gearshape')).fontSize($r('sys.float.Title_S')),
      action: () => this.getUIContext().getRouter().pushUrl({ url: 'pages/SettingsPage' })
    }]
    return [...vncOptions, ...regularOptions];
  }

  @Builder
  hideVKeyButton() {
    Button('▼', { buttonStyle: ButtonStyleMode.TEXTUAL })
      .height(this.keyMetrics.height)
      .width(this.keyMetrics.actionWidth)
      .borderRadius(this.keyMetrics.radius)
      .margin(this.keyMetrics.margin)
      .padding({ left: this.keyMetrics.padding, right: this.keyMetrics.padding })
      .fontSize(this.keyMetrics.actionFontSize)
      .fontColor($r('app.color.ag_ink'))
      .attributeModifier(this.immersiveButton)
      .onClick(() => {
        this.showVirtKey = false
      })
  }

  private startGuestBridge(): void {
    const dir = '/run/antigravity-bridge';
    const command = 'if ! command -v node >/dev/null || ! command -v agy >/dev/null; then ' +
      "printf '%s\\n' '请先在 CLI 工具中检查或安装本机 CLI。'; " +
      "elif ! command -v flock >/dev/null; then printf '%s\\n' '缺少 util-linux 的 flock。'; else " +
      'mkdir -p ' + dir + ' /mnt/share /run/antigravity-studio && (mountpoint -q ' + dir +
      ' || mount -t 9p -o trans=virtio,version=9p2000.L,ro ' + LOCAL_ACP_MOUNT + ' ' + dir +
      ') && (mountpoint -q /mnt/share || mount -t 9p -o trans=virtio,version=9p2000.L hostshare /mnt/share)' +
      ' && { nohup flock -n /run/antigravity-studio/bridge.lock node ' + dir + '/' + LOCAL_ACP_ASSET +
      " >>/tmp/agy-acp-bridge.log 2>&1 </dev/null & printf '%s\\n' '已提交桥接启动请求。回到对话页连接即可。'; }; fi\n";
    this.sendInput(command);
  }

  private localToolMenu(): MenuElement[] {
    return [
      { value: '检查 CLI 版本', action: (): void => { this.sendInput('agy --version\n'); } },
      { value: '安装本机 CLI', action: (): void => { this.sendInput('apt-get update && apt-get install -y ca-certificates curl xz-utils && if ! command -v node >/dev/null 2>&1; then curl -fsSL https://nodejs.org/dist/v24.22.1/node-v24.22.1-linux-arm64.tar.xz -o /tmp/node.tar.xz && mkdir -p /opt/node && tar -xJf /tmp/node.tar.xz -C /opt/node --strip-components=1 && ln -sf /opt/node/bin/node /usr/local/bin/node && ln -sf /opt/node/bin/npm /usr/local/bin/npm; fi && curl -fsSL https://antigravity.google/cli/install.sh | bash\n'); } },

    ];
  }

  private terminalBackgroundIsLight(): boolean {
    return terminalColorIsLight(this.termBgColor)
  }

  private terminalChromeMainColor(): string {
    return this.terminalBackgroundIsLight() ? '#17212B' : '#D6DEE9'
  }

  private terminalChromeMutedColor(): string {
    return this.terminalBackgroundIsLight() ? '#41515F' : '#BED1E9'
  }

  private terminalChromeActionColor(): string {
    return this.terminalBackgroundIsLight() ? '#174E8C' : '#C2D8FF'
  }

  @Builder
  buildAntigravityQuickBar() {
    Row({ space: 8 }) {
      Text('>_').fontFamily('monospace').fontSize(14).fontColor(this.terminalChromeMutedColor()).accessibilityLevel('no')
      Text(this.serialBootstrapBusy ? '准备控制服务…' : 'Bash').fontSize(13).fontWeight(FontWeight.Medium).fontColor(this.terminalChromeMainColor())
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        .accessibilityText(this.serialBootstrapBusy ? '准备控制服务' : 'Bash')
      Button('启动桥接', { buttonStyle: ButtonStyleMode.TEXTUAL })
        .enabled(!this.serialBootstrapBusy)
        .height(48).fontSize(14).fontColor(this.terminalChromeActionColor()).accessibilityText('在本机终端启动会话桥接').onClick((): void => this.startGuestBridge())
      Button('CLI 工具', { buttonStyle: ButtonStyleMode.TEXTUAL })
        .enabled(!this.serialBootstrapBusy)
        .height(48).fontSize(13).fontColor(this.terminalChromeMainColor()).accessibilityText('打开 CLI 工具菜单')
        .bindMenu(this.localToolMenu())
      }.width('100%').padding({ left: 17, right: 17 }).backgroundColor(this.termBgColor)
  }

  build() {
    Column() {
      this.buildAntigravityQuickBar()
      Web({
        src: $rawfile('term/term.html'),
        controller: this.webviewController
      })
        .javaScriptProxy({
          object: this,
          name: 'native',
          methodList: ['sendInput', 'resize', 'load',
            'getFontSize', 'getFontFamily',
            'getCursorShape', 'getCursorBlink',
            'getLigatures', 'getItalic',
            'getBackgroundColor', 'getBackgroundImage', 'getBackgroundBlur',
            'getUserFonts',
            'setApplicationMode',
            'onAvailableFontsDetected'],
          controller: this.webviewController,
          asyncMethodList: [],
          permission: `{
          "javascriptProxyPermission": {
            "urlPermissionList": [
              {
                "scheme": "resource",
                "host": "rawfile",
                "port": "",
                "path": ""
              }
            ]
          }
        }`
        })
        .backgroundColor(this.termBgColor)
        .layoutWeight(1)
        .bindContextMenu(this.contextMenu(this.webviewController), ResponseType.RightClick)
      if (this.virtKeyEnabled) {
        if (this.showVirtKey) {
          this.buildVirtualKeys()
        } else {
          this.buildShowVirtualKeysButton()
        }
      }
    }
    .height('100%')
    .width('100%')
    .onAreaChange((_old: Area, next: Area): void => {
      const width = Number(next.width)
      if (!Number.isFinite(width) || width <= 0 || Math.abs(width - this.terminalWidth) < 0.1) return
      this.terminalWidth = width
      this.keyMetrics = getVirtualKeyMetrics(width)
    })
  }

  @Builder
  buildShowVirtualKeysButton() {
    Column() {
      Button('▲', { buttonStyle: ButtonStyleMode.TEXTUAL })
        .width(this.keyMetrics.expandWidth)
        .height(16)
        .fontSize(Math.min(16, this.keyMetrics.expandWidth / 3.6))
        .borderRadius(this.keyMetrics.radius)
        .fontColor($r('app.color.ag_ink'))
        .padding({ left: this.keyMetrics.padding, right: this.keyMetrics.padding })
        .attributeModifier(this.immersiveButton)
        .onClick(() => {
          this.showVirtKey = true
        })
    }
    .width('100%')
  }

  @Builder
  buildVirtualKeys() {
    Column() {
      if (this.fnPressed) {
        Row() {
          this.toggleFnKey('FN', () => this.toggleFn());
          this.buildVKey('F1', FunctionKeySequences.F1);
          this.buildVKey('F2', FunctionKeySequences.F2);
          this.buildVKey('F3', FunctionKeySequences.F3);

          Row().layoutWeight(1);

          this.buildVKey('F4', FunctionKeySequences.F4);
          this.buildVKey('F5', FunctionKeySequences.F5);
          this.buildVKey('F6', FunctionKeySequences.F6);
          this.settingsButton();
        }
        .width('100%')
        .padding({ left: this.keyMetrics.rowMargin, right: this.keyMetrics.rowMargin })

        Row() {
          this.buildVKey('F7', FunctionKeySequences.F7);
          this.buildVKey('F8', FunctionKeySequences.F8);
          this.buildVKey('F9', FunctionKeySequences.F9);

          Row().layoutWeight(1);

          this.buildVKey('F10', FunctionKeySequences.F10);
          this.buildVKey('F11', FunctionKeySequences.F11);
          this.buildVKey('F12', FunctionKeySequences.F12);
          this.hideVKeyButton();
        }
        .width('100%')
        .padding({ left: this.keyMetrics.rowMargin, right: this.keyMetrics.rowMargin })
      } else {
        Row() {
          this.buildVKey('ESC', NormalKeySequences.ESC);
          this.toggleFnKey('FN', () => this.toggleFn());
          this.buildVKey('/', '/', '/');

          Row().layoutWeight(1);

          this.buildVKey('PGUP', NormalKeySequences.PGUP);
          this.buildVKey('HOME', NormalKeySequences.HOME);
          this.buildVKey('↑', NormalKeySequences.UP, NormalKeySequences.UP_APP);
          this.buildVKey('END', NormalKeySequences.END);

          this.settingsButton();
        }
        .width('100%')
        .padding({ left: this.keyMetrics.rowMargin, right: this.keyMetrics.rowMargin })

        Row() {
          this.buildVKey('TAB', NormalKeySequences.TAB);
          this.toggleCtrlKey('CTRL', () => this.toggleCtrl());
          this.buildVKey('-', '-', '-');

          Row().layoutWeight(1);

          this.buildVKey('PGDN', NormalKeySequences.PGDN);
          this.buildVKey('←', NormalKeySequences.LEFT, NormalKeySequences.LEFT_APP);
          this.buildVKey('↓', NormalKeySequences.DOWN, NormalKeySequences.DOWN_APP);
          this.buildVKey('→', NormalKeySequences.RIGHT, NormalKeySequences.RIGHT_APP);
          this.hideVKeyButton();
        }
        .width('100%')
        .padding({ left: this.keyMetrics.rowMargin, right: this.keyMetrics.rowMargin })
      }
    }.width('100%')
  }

  async saveShowVirtKey() {
    await savePreference(appOption.showVirtKey, this.showVirtKey, this.getUIContext())
    if (!this.showVirtKey) {
      this.getUIContext().getPromptAction().showToast({
        message: $r('app.string.hide_virtual_key_toast'),
        duration: 5000
      })
    }
  }

  private toggleCtrl(): void {
    this.ctrlPressed = !this.ctrlPressed;
  }

  private toggleShift(): void {
    this.shiftPressed = !this.shiftPressed;
  }

  private toggleFn(): void {
    this.fnPressed = !this.fnPressed;
  }
  //  ============== for javascript in ArkWeb ================

  sendInput(data: string, inputEpoch: number = SerialConsole.inputEpoch()): void {

    // 引导期间拒绝输入，包含粘贴、快捷键和调整尺寸的控制序列。
    if (!SerialConsole.acceptsInput(inputEpoch)) return

    const modifierResult = applyVirtualKeyModifiers(data, this.ctrlPressed, this.shiftPressed)
    data = modifierResult.data

    if (modifierResult.ctrlConverted) {
      hilog.info(DOMAIN, 'WebTerminal', 'sendInput with Ctrl, converted to control char');
    }
    if (modifierResult.shouldResetCtrl) {
      this.toggleCtrl()
    }

    let buffer = stringToArrayBuffer(data, 'utf-8');
    SerialConsole.sendUserInput(buffer, inputEpoch)

    // Ctrl: 一次性模式，发送后自动重置 | Shift: 状态保持，需要用户手动点击取消
  }

  async load(): Promise<void> {
    this.webviewController.runJavaScript('exports.setFocused(true)')
    const loadEpoch = ++this.serialLoadEpoch
    if (this.unsubscribeSerial) this.unsubscribeSerial()
    this.unsubscribeSerial = undefined
    const unsubscribe = await SerialConsole.subscribe((d: ArrayBuffer): void => this.onData(d), (): void => {
      void this.onShutdown()
    }, true)
    if (loadEpoch !== this.serialLoadEpoch) { unsubscribe(); return }
    this.unsubscribeSerial = unsubscribe
    const vmStatus = AppStorage.get(appOption.currentEmulatorStatus) as string | undefined
    if (vmStatus === 'ABNORMAL') {
      const message = this.getUIContext().getHostContext()?.resourceManager.getStringByNameSync('pm_status_qmp_connect_failed')
        ?? 'Failed to connect to QMP (please restart app)'
      const text = util.TextEncoder.create('utf-8').encodeInto('\r\n' + message + '\r\n')
      const base64 = new util.Base64Helper().encodeToStringSync(text)
      this.webviewController.runJavaScript(`exports.writeBase64("${base64}", ${this.applicationMode})`)
    }
  }

  async resize(width: number, height: number): Promise<void> {
    hilog.info(DOMAIN, "WebTerminal", 'on resize: %{public}d, %{public}d', width, height)

    if (this.resizeTimeout !== undefined) {
      clearTimeout(this.resizeTimeout!!)
      this.resizeTimeout = undefined
    }
    if (SerialConsole.isInputBusy()) return
    const inputEpoch = SerialConsole.inputEpoch()
    this.resizeTimeout = setTimeout(() => {
      this.resizeTimeout = undefined
      this.sendInput('\x1b' + `[8;${height};${width}t`, inputEpoch)
    }, 100)
  }

  // 性能优化：输出缓冲区
  private pendingChunks: Uint8Array[] = [];
  private flushTimeoutID: number | undefined = undefined;
  private readonly FLUSH_INTERVAL = 16; // 60FPS (16.6ms)

  private onData(ab: ArrayBuffer) {
    try {
      // 将收到的数据块加入队列
      this.pendingChunks.push(new Uint8Array(ab));

      // 如果没有正在等待的 Flush 任务，则调度一个
      if (this.flushTimeoutID === undefined) {
        this.flushTimeoutID = setTimeout(() => {
          this.flushData();
        }, this.FLUSH_INTERVAL);
      }
    } catch (e) {
      hilog.error(DOMAIN, 'WebTerminal', 'onData failed: %{public}s', JSON.stringify(e));
    }
  }

  private flushData() {
    this.flushTimeoutID = undefined;

    if (this.pendingChunks.length === 0) return;

    try {
      // 1. 计算总长度
      let totalLength = 0;
      for (const chunk of this.pendingChunks) {
        totalLength += chunk.length;
      }

      // 2. 合并所有 Chunk
      const merged = new Uint8Array(totalLength);
      let offset = 0;
      for (const chunk of this.pendingChunks) {
        merged.set(chunk, offset);
        offset += chunk.length;
      }

      // 清空缓冲区
      this.pendingChunks = [];

      // 3. 检测清屏信号
      // 检查合并后的数据是否包含 \x1b[H\x1b[J 的字面量转义序列
      if (merged.length >= 12 &&
        merged[0] === 0x5C && merged[1] === 0x78 && merged[2] === 0x31 && merged[3] === 0x62 && // \x1b
        merged[4] === 0x5B && merged[5] === 0x48 && // [H
        merged[6] === 0x5C && merged[7] === 0x78 && merged[8] === 0x31 && merged[9] === 0x62 && // \x1b
        merged[10] === 0x5B && merged[11] === 0x4A // [J
      ) {
        const clearCmd = '\\x1b[3J';
        const encoder = util.TextEncoder.create('utf-8');
        const clearBytes = encoder.encodeInto(clearCmd);
        const clearBase64 = new util.Base64Helper().encodeToStringSync(clearBytes);
        this.webviewController.runJavaScript(`exports.writeBase64("${clearBase64}", ${this.applicationMode})`);
      }

      // 4. 发送合并后的数据
      const base64Helper = new util.Base64Helper();
      const base64 = base64Helper.encodeToStringSync(merged);
      this.webviewController.runJavaScript(`exports.writeBase64("${base64}", ${this.applicationMode})`);

    } catch (e) {
      hilog.error(DOMAIN, 'WebTerminal', 'flushData failed: %{public}s', JSON.stringify(e));
      // 出错时也要清空缓冲区，避免积压
      this.pendingChunks = [];
    }
  }

  private async onShutdown() {
    hilog.info(DOMAIN, 'WebTerminal', 'qemu system exited');
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    await context?.terminateSelf()
  }

  getFontSize(): number | null {
    return this.fontSize
  }

  getFontFamily(): string {
    return this.fontFamily
  }

  getCursorShape(): string | null {
    return this.cursorShape
  }

  getCursorBlink(): boolean | null {
    return this.cursorBlink
  }

  getDeviceType(): string {
    return deviceInfo.deviceType;
  }

  onFontSizeChanged() {
    this.webviewController.runJavaScript(`exports.setFontSize(${this.fontSize})`)
  }

  onFontFamilyChanged() {
    // Read directly from AppStorage to ensure we get the updated value
    const family = AppStorage.get<string>(appOption.terminalFontFamily) ?? 'Default';
    hilog.info(DOMAIN, 'WebTerminal', 'onFontFamilyChanged: %{public}s', family);
    // Use JSON.stringify to safely escape any special characters in font name
    this.webviewController.runJavaScript(`exports.setFontFamily(${JSON.stringify(family)})`)
      .catch((err: Error) => {
        hilog.error(DOMAIN, 'WebTerminal', 'setFontFamily failed: %{public}s', JSON.stringify(err));
      })
  }

  onCursorShapeChanged() {
    this.webviewController.runJavaScript(`exports.setCursorShape('${this.cursorShape}')`)
  }

  onCursorBlinkChanged() {
    this.webviewController.runJavaScript(`exports.setCursorBlink(${this.cursorBlink})`)
  }

  getLigatures(): boolean {
    return this.termLigatures
  }

  getItalic(): boolean {
    return this.termItalic
  }

  getBackgroundColor(): string {
    return normalizeTerminalColor(this.termBgColor)
  }

  getBackgroundBlur(): number {
    return this.termBgBlur
  }

  getBackgroundImage(): string {
    return this.backgroundImageDataUrl()
  }

  getUserFonts(): string {
    const fonts = AppStorage.get<UserFont[]>(appOption.terminalUserFonts) ?? []
    const list: UserFontData[] = []
    for (const f of fonts) {
      const data: UserFontData = { name: f.name, dataUrl: fileToDataUrl(f.file) }
      if (data.dataUrl.length > 0) {
        list.push(data)
      }
    }
    return JSON.stringify(list)
  }

  private backgroundImageDataUrl(): string {
    const fileName = AppStorage.get<string>(appOption.terminalBackgroundImage) ?? ''
    if (fileName.length === 0) {
      return ''
    }
    const filesDir = AppStorage.get<string>(appOption.appFilesDir) ?? ''
    return fileToDataUrl(`${filesDir}/terminal_bg/${fileName}`)
  }

  onBgColorChanged() {
    this.webviewController.runJavaScript(`exports.setBackgroundColor(${JSON.stringify(normalizeTerminalColor(this.termBgColor))})`)
  }

  onBgImageChanged() {
    this.webviewController.runJavaScript(`exports.setBackgroundImage(${JSON.stringify(this.backgroundImageDataUrl())})`)
  }

  onBgBlurChanged() {
    this.webviewController.runJavaScript(`exports.setBackgroundBlur(${this.termBgBlur})`)
  }

  onUserFontsChanged() {
    const json = this.getUserFonts()
    this.webviewController.runJavaScript(`exports.registerUserFonts(${JSON.stringify(json)})`)
  }

  onLigaturesChanged() {
    this.webviewController.runJavaScript(`exports.setLigatures(${this.termLigatures})`)
  }

  onItalicChanged() {
    this.webviewController.runJavaScript(`exports.setItalic(${this.termItalic})`)
  }

  setApplicationMode(mode: boolean) {
    this.applicationMode = mode
    hilog.info(DOMAIN, 'WebTerminal', 'set applicationMode to %{public}s', this.applicationMode);
  }

  // Called from WebView when monospace font detection completes.
  // Receives a JSON array of available monospace font names.
  onAvailableFontsDetected(json: string): void {
    try {
      const fonts: string[] = JSON.parse(json);
      hilog.info(DOMAIN, 'WebTerminal', 'Available monospace fonts: %{public}s', fonts.join(', '));
      AppStorage.setOrCreate(appOption.availableFontFamilies, fonts);
    } catch (e) {
      hilog.error(DOMAIN, 'WebTerminal', 'Failed to parse available fonts: %{public}s', JSON.stringify(e));
    }
  }
}
