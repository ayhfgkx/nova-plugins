# 字母光标键位：1.0.6 宿主导航桥

本文记录独立字母插件所需的配套宿主接口；这些接口尚不是原版 Nova 1.0.6 已发布的 API，宿主实现须在主程序仓库另行评审。本仓库只交付 Plugin API v2 插件，通过函数存在性检测降级。参考 Vim 光标键位：插件决定按键行为，宿主执行受控动作。

## 插件与宿主的边界

字母搜索、首字母匹配、重复循环、Ctrl/Alt、定位前后、命中/全部字母范围及设置都在插件。宿主不硬编码定位策略，旧注册表仅作迁移来源。

宿主提供精确输入片段、光标移动及 Windows 按键交付、修饰键配对、补注入与可选普通钩子。高权限捕获还依赖导航桥宿主安装的配套管理员助手 `NovaKeyHookHost.exe`；客户端只接受 HKLM 32 位 `Software\Nova` 的 `WeaselRoot` 登记安装目录中的助手。插件只发布受控请求，不安装或启动 exe，不调用系统钩子，不获得任意属性写权限。助手未安装或授权失败时，宿主应撤销高权限请求并将设置回退为关闭。插件包不得包含助手、DLL 或其他可执行文件。

## 导航接口

- `nova.navigation(ctx)` 返回副本 `{input,raw,cursor,focused,segments={{from,to},…}}`，不可用时 nil。cursor/from/to 都是原始按键串零基位置，to 不含。input 是内部自然码串。
- 分段与字母行 LetterBreaks 同源：候选词块内再切音节，辅助码跟随音节，英文/typo 字面量段保持整段，再映射到 raw。显式撇号/空格参与分界但不属于导航段。例如 raw=nihcabc、分段 ni|hc|abc 时，范围为 [0,2)、[2,4)、[4,7)。
- `nova.move_cursor(ctx,raw_position,before)` 仅在当前会话 on_key 有效；位置须为 [0,#raw] 内整数。before=true 只准片段起点，焦点取右侧目标；typo 无备选时不虚构候选焦点。
- 请求排队，在回调成功退出、恢复沙盒计量后校验当前状态，执行并刷新一次。回调失败丢弃请求；成功导航强制 Accepted，避免重复派发。其他会话的 ctx 不可调用。

宿主通过 `nova_navigation_session` 私有会话 token 关联 hook/全拼/树组件；不同组件获得的 Context userdata 不保证 Lua 相等，不能用 userdata 作跨组件身份。只有组件 attach 创建 token，lookup 不创建；组件 fini 按原 token 释放，最后一个所有者清除属性，旧组件不可撤销新会话。token 及可变 env 不向插件开放。

## Windows 按键交付

`nova.capture_keys(ctx,{modifier,scope,mask,hook,elevated})` 仅在当前 on_filter/on_key 发布本插件快照。modifier 只接受 4（Ctrl）或 8（Alt）；scope 0（仅 mask）或 1（全部 A–Z），mask 为 26 位整数。hook/elevated 默认均为 false；插件只有在两个开关均开启时才请求 elevated=true；nil 撤销本插件快照。禁用/异常、输入或树变化、commit、空输入及 ascii 模式使旧快照失效；commit notifier 立即撤销，不等下一次按键。高权限助手是否可用及授权状态由宿主验证，请求不等于已捕获。

UAC 只能从设置界面的明确用户操作发起，不能由按键回调触发；取消、助手缺失或启动失败应回退设置。关闭 elevated、hook 或插件时须撤销捕获并停止对应助手会话。不支持安全桌面或其他用户；与 AHK 等外部钩子的优先级及兼容性须实测，不承诺绝对压制。

宿主按插件优先级选择有效快照，发布 `nova_key_capture=v1,modifier,scope,mask,hook,elevated`。Windows 严格解析，损坏/缺失/不支持值默认不接管。C++ HandleLetterJump 提前消费路径移除，原键进入 Rime hook。UI 是否关闭不影响控制数据传输。

## 测试日志

Windows 开关为 HKCU/Software/Nova 下 DWORD NovaLetterJumpTrace=1，默认关闭；宿主下发 nova_navigation_trace=1。设置后切换输入会话或刷新设置使其下发。

`nova.trace(event,fields)` 只接收位置、长度、修饰键、掩码、状态和原因等白名单标量；输入和候选正文不写入。缺少此函数不影响插件功能。

| 层 | 锚点 | 用途 |
|---|---|---|
| 插件 | capture_requested、target_selected、target_miss、navigation_requested、key_release | 判键、循环、范围和目标 |
| 沙盒桥 | capture_published/cleared、navigation_requested/applied/rejected | 快照及事务 |
| 导航 | snapshot.reject、move.request/apply/reject | 上下文、坐标与单次刷新 |
| Windows | capture_received/invalid/cleared、route_hit/miss/dispatch/replay、hook_arm/disarm | 路由、快捷键回放及生命周期 |

TSF trace 位于 %TEMP%/rime.nova/nova_letter_trace.log（目录存在时）。Lua 通过 Rime 日志系统记录，搜索 nova_navigation。生产日志不记录 raw/input/候选正文。

## 红线边界

候选保护和 aux/typo 时 add_alts 拒绝逻辑保留。宿主扩展只用于用户主动导航，不允许插件改输入或候选。作者约定对 aux/typo 时“增强插件什么都不做”的表述是否包含主动导航，仍需维护者在接受 PR 时明确；本文不宣称已获批准。
