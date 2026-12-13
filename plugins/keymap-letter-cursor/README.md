# 字母光标键位

按修饰键加字母，直接把拼音或编码光标移到对应位置。默认用 Ctrl + A–Z，只在中文输入中有未上屏内容时处理。

**需要带导航桥的 Nova 1.0.6 宿主；原版 1.0.6 不能直接支持。** 宿主必须提供 `nova.navigation`、`nova.move_cursor` 和 `nova.capture_keys`。缺少任何一个接口，插件不截键、不移动光标、不修改候选。manifest 的最低版本号只表示基础插件格式兼容。

| 设置 | 作用 |
|---|---|
| 修饰键 | Ctrl（默认）、Alt，或关闭 |
| 任意字母后 | 在用户实际输入的拼音或编码中匹配字母，停在该字母后 |
| 片段前（默认） | 匹配片段首字母，停在该片段前 |
| 片段后 | 匹配片段首字母，停在该片段后 |
| 仅命中字母 | 没有目标时把快捷键交还当前应用（默认） |
| 全部字母 | 没有目标时也吃掉所选修饰键加 A–Z |
| 普通窗口按键钩子 | 默认关闭；启用后捕获普通窗口按键，不会自动提权 |
| 高权限热键捕获 | 默认关闭；需要匹配宿主提供的管理员助手，先启用普通钩子，再由设置界面显式发起 UAC 授权；不支持 UAC 安全桌面或其他用户；关闭后停止高权限捕获 |

例如原始输入分为 `ni|hc|abc`：按 Ctrl + A，任意字母后停在 a 后；片段前停在 abc 前；片段后停在 abc 后。片段前、片段后模式都按首字母 a 匹配，B、C 不命中这一片段。

没有焦点时从左边第一个匹配开始；已有焦点时从当前光标向右找，下次继续找，走到末尾后回到左边。定位使用宿主提供的原始输入位置与片段映射，不用引擎内部自然码猜位置。

只处理完全匹配的修饰键与小写字母按下事件。额外按 Shift、Super，其他修饰键、非字母或松键事件都继续原有处理。目标移动失败时交还应用，避免误吞快捷键。与其他光标键位插件重叠时，请只启用一套。

高权限热键捕获需要与导航桥宿主配套安装的管理员助手 `NovaKeyHookHost.exe`；只导入本插件不会安装助手或获得管理员权限。客户端只接受 HKLM 32 位 `Software\Nova` 的 `WeaselRoot` 所登记安装目录中的助手，不接受插件自带 exe。插件仅在普通窗口按键钩子和「捕获高权限热键」均开启时发布 `elevated=true`。宿主须在设置界面显式发起 UAC 授权，输入过程中不自动提权；助手缺失、用户取消授权或启动失败时应回退为关闭。关闭任一开关或停用插件后，宿主须撤销捕获并停止对应助手会话。重启不会自动提权，需在设置里关闭后重新开启授权。

设置显示「已授权助手」只表示助手获得授权；仅在有效组字期间请求捕获，**不代表当前已捕获**。助手只服务同一 SID、同一会话、默认桌面的客户端。

捕获仅面向同一用户当前会话；不支持 UAC 安全桌面或其他用户。AHK 等软件的钩子顺序、权限和窗口状态会影响交付，**不保证压制所有 AHK 热键**，需要在实际应用中验证。

需要排查时，可由宿主设置会话属性 `nova_navigation_trace=1`，或开启 Windows 注册表 `NovaLetterJumpTrace=1`。日志仅记录键码、修饰键、模式、光标、目标、片段数和捕获掩码等状态，不记录原始输入或候选正文；缺少 `nova.trace` 时仍可正常使用。

此插件用 hook 表达动态匹配和设置；过滤回调只发布键盘捕获快照，返回 `nil`，不改候选。没有新增 capability：官方 1.0.6 校验器只接受既有能力名，这些导航接口由宿主导航桥自行约束。

## 独立安装与打包

此插件在 `nova-plugins` 仓库独立构建和发布，不随主程序安装包携带插件源码。主程序只提供通用导航桥和上述配套助手；插件需另行导入。包内仅允许 `manifest.yaml`、`README.md`、`hook.lua`，不包含 exe 或 DLL。

在 `nova-plugins` 仓库根目录运行（Python 3.10+；Lua 回归需 Lua 5.3+）：

```bash
python3 scripts/novaplugin.py seal plugins/keymap-letter-cursor
python3 scripts/novaplugin.py check plugins/keymap-letter-cursor --quanpin scripts/nova_quanpin.txt
# 已只 seal 当前插件；使用官方确定性构建，生成 dist 与市场索引
python3 scripts/build_registry.py
python3 scripts/build_registry.py --check
python3 scripts/novaplugin.py check dist/keymap-letter-cursor.novaplugin --quanpin scripts/nova_quanpin.txt
python3 scripts/test_letter_cursor_package.py
lua scripts/test_letter_cursor_plugin.lua
```

生成的 `dist/keymap-letter-cursor.novaplugin` 可在匹配宿主的「插件 → 导入插件…」中单独安装；不要将源码直接复制进用户插件目录。Windows 未安装 Lua CLI 时，可借用宿主仓库 `nova/tests/run_lua_script.py` 和已安装 Rime DLL 的 Lua 导出运行同一回归；只读 DLL，不修改安装目录：

```powershell
python ../nova-upstream-locator/nova/tests/run_lua_script.py scripts/test_letter_cursor_plugin.lua --dll "C:/Program Files/Nova/<带导航桥的版本>/rime.dll"
```

Lua 回归用桩验证导航策略、默认关闭、会话隔离及缺桥降级，不证明真实 TSF、UAC、助手 IPC 或 AHK 兼容性。上游源码 PR 按官方流程只提交此插件目录、对应 dist/索引条目及相关测试和边界说明；导航桥和助手的宿主 PR 另行评审。
