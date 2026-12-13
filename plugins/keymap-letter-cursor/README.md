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
| 启用普通窗口钩子 | 默认关闭；启用后捕获普通窗口按键，切换后立即生效 |
| 启用高权限钩子 | 默认关闭；以管理员权限接管修饰键加字母，用于压制管理员级热键（如管理员运行的 AHK）。勾选会自动启用普通窗口钩子并请求授权；关闭普通窗口钩子会同时关闭它 |

例如原始输入分为 `ni|hc|abc`：按 Ctrl + A，任意字母后停在 a 后；片段前停在 abc 前；片段后停在 abc 后。片段前、片段后模式都按首字母 a 匹配，B、C 不命中这一片段。

没有焦点时从左边第一个匹配开始；已有焦点时从当前光标向右找，下次继续找，走到末尾后回到左边。定位使用宿主提供的原始输入位置与片段映射，不用引擎内部自然码猜位置。

只处理完全匹配的修饰键与小写字母按下事件。额外按 Shift、Super，其他修饰键、非字母或松键事件都继续原有处理。目标移动失败时交还应用，避免误吞快捷键。与其他光标键位插件重叠时，请只启用一套。

「启用普通窗口钩子」默认关闭；开启后只在有未上屏内容、且本次组字有效时接管修饰键加字母；修饰键选「关闭」即完全停用。两个开关联动：勾选「启用高权限钩子」会自动勾上普通窗口钩子，取消普通窗口钩子会同时取消高权限钩子并退出助手。切换开关立即生效，无需重启应用（升级安装包本身才需要重启使用输入法的程序）。

捕获只在同一用户、同一会话、默认桌面的前台编辑焦点内进行。AHK 等软件的钩子顺序、权限和窗口状态会影响交付，**不保证压制所有 AHK 热键**，需要在实际应用中验证。

需要排查时，可由宿主设置会话属性 `nova_navigation_trace=1`，或开启 Windows 注册表 `NovaLetterJumpTrace=1`。日志仅记录键码、修饰键、模式、光标、目标、片段数和捕获掩码等状态，不记录原始输入或候选正文；缺少 `nova.trace` 时仍可正常使用。

此插件用 hook 表达动态匹配和设置；过滤回调只发布键盘捕获快照，返回 `nil`，不改候选。没有新增 capability：官方 1.0.6 校验器只接受既有能力名，这些导航接口由宿主导航桥自行约束。

## 独立安装与打包

此插件在 `nova-plugins` 仓库独立构建和发布，不随主程序安装包携带插件源码。主程序只提供通用导航桥；插件需另行导入。包内仅允许 `manifest.yaml`、`README.md`、`hook.lua`，不包含 exe 或 DLL。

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

Lua 回归用桩验证导航策略、默认关闭、会话隔离及缺桥降级，不证明真实 TSF 或 AHK 兼容性。上游源码 PR 按官方流程只提交此插件目录、对应 dist/索引条目及相关测试和边界说明；导航桥的宿主 PR 另行评审。
