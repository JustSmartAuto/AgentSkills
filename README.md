# AgentSkills

面向工业自动化、机器视觉和工控机远程运维场景的智能体技能与工具集合。

## 技能列表

目前共有 20 个技能，位于 `.trae/skills/`（`skill-creator` 在 `.codebuddy/skills/` 中也有一份）。每个技能的入口为 `SKILL.md`。

### 工控机远程运维

| 技能 | 用途 |
| --- | --- |
| `http-shell-ipc-powershell` | 通过 HTTP Shell 在工控机上执行 PowerShell、传输文件及使用 noVNC 桌面（不走 SSH） |
| `ipc-screenshot` | 远程截取工控机桌面并下载截图，配合 `http-shell-ipc-powershell` 使用 |
| `ipc-build-deploy` | 将少量改动的源码增量同步到工控机并运行 `build.py` 编译（可选 `--kill`） |
| `ipc-multi-user-remote` | 配置工控机多用户并发登录，提供 VNC 5902 与隐藏 HTTP Shell 10023 |
| `ipc-autologon` | 配置 Windows 开机自动登录（AutoAdminLogon），保证无人值守时控制台会话存在 |
| `ipc-internet-bridge` | 让同网段终端通过工控机 ICS 共享上网，仅用 Windows 自带功能 |
| `proxy-joint-debug` | 联调本机与工控机之间的代理、时钟、DNS 和透明代理网络 |
| `remote-wsl2-alpine-install` | 通过 HTTP Shell 在远程 Windows 离线部署 WSL2 Alpine，可配置 OpenSSH 与 SSHFS |

### 机器视觉与配方

| 技能 | 用途 |
| --- | --- |
| `vpp-toolblock-scripts` | 读取、修改并校验 Cognex VisionPro ToolBlock 内嵌 C# 脚本（自动备份、编译校验） |
| `cognex-insight-xlsx-analyzer` | 分析 Cognex In-Sight 表格作业，生成伪代码、说明文档和单文件 HTML |
| `reload-recipe` | 让运行中的检测软件从磁盘重新加载配方（界面或 MQTT 命令） |
| `mqtt-commands` | 通过 MQTT 控制安全带检测软件（登录、强制 OK、手动触发、重载配方、查询状态） |
| `training-dataset-import` | 将 X-AnyLabeling/合成数据批量写入工控机 MariaDB 的 `training_*` 表 |

### CAD 与图像

| 技能 | 用途 |
| --- | --- |
| `solidcraft` | 通过 MCP 驱动 SolidCraft 参数化 3D 建模，保存 `.sc` 并导出 STEP/STL |
| `ip-as-logo` | 生成风格统一、简洁可爱的拟人次元方形角色 Logo（可一次产出六个候选） |
| `oil-icon-main` | 生成风格统一的成套透明 PNG 图标（宫格生图、切分、去背景） |

### 文档、源码与工具

| 技能 | 用途 |
| --- | --- |
| `cs-xml-bundle` | 把项目里的可读文本（源码与配置）打包成单个 XML，并按原字节还原 |
| `docs-html-to-markdown` | 把 `docs/` 下保存的 HTML 网页整理为 Markdown 并更新文档索引 |
| `matrix-send` | 向预设的 Matrix 房间发送文本消息 |
| `skill-creator` | 创建和维护智能体技能 |

## 目录结构

```text
.
├── .codebuddy/
│   └── skills/        # CodeBuddy 技能（当前含 skill-creator）
├── .trae/
│   ├── skills/        # 各技能的说明与配套脚本（20 个，入口为 SKILL.md）
│   ├── openness/      # TIA Portal Openness 导出工具（C# 项目）
│   ├── plcwork/       # PLC 项目、导出文件及工作资料
│   │   ├── 1006A_V21/ # TIA Portal 项目
│   │   └── export/    # 导出清单（manifest.csv）、XML 与日志
│   └── documents/     # 文档资料
├── tools/             # 远程运维及命令行工具
├── LICENSE
└── README.md
```

## 使用方式

每个技能位于 `.trae/skills/<技能名>/`，入口为对应的 `SKILL.md`；CodeBuddy 环境使用 `.codebuddy/skills/<技能名>/`。使用前请阅读技能说明，确认适用场景、运行前提、参数及安全注意事项；配套脚本通常位于该技能的 `scripts/` 目录，配套资源位于 `assets/` 或 `bin/` 目录。

部分技能依赖 Windows、PowerShell、工控机 HTTP Shell 服务或厂商软件（如 Cognex VisionPro、SolidCraft、TIA Portal），并包含项目特定路径（如 `192.168.1.99`、`192.168.1.251`、`C:\JustSmart`）和网络配置。实际使用时请按现场环境调整，不要直接对生产设备执行未经验证的修改。

## 安全说明

- 修改 PLC、视觉配方或生产软件前，先备份原始文件并确认可恢复。
- 远程操作前确认目标工控机，避免误操作其他设备。
- 涉及开机自动登录、多用户会话、代理与网络共享的技能会改变系统配置，需获得授权后再执行。
- 本仓库可能包含体积较大的工程文件、可执行文件和归档，克隆前请留意磁盘空间。
- `tools/` 中的系统维护工具应仅在获得授权并了解其影响后使用。

## 远端仓库

<https://github.com/JustSmartAuto/AgentSkills>
