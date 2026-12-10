# Codex Third Party Launcher

一个 macOS 启动器，让官方 Codex Desktop 和使用第三方 Responses API 网关的实例同时运行。启动时填写 Base URL 和 API key，启动器从 `<base-url>/models` 获取模型，然后用模型 ID 填充 Codex 原生模型菜单。

## 安装

发布包支持 Apple Silicon 和 Intel Mac，最低要求 macOS 14。

1. 从 GitHub Releases 下载对应架构的安装包，双击并安装到当前用户。Apple Silicon 选 `Codex-Third-Party-<版本>-arm64.pkg`，Intel Mac 选 `Codex-Third-Party-<版本>-x86_64.pkg`。 [GitHub Releases](https://github.com/diverpet/codex-third-party-launcher/releases)
2. 在 Finder 打开 `~/Applications/Codex Third Party.app`。首次运行会检查本机安装的官方 ChatGPT.app，校验 OpenAI 签名，再复制到 `~/Applications/.codex-thirdparty/`。
3. 如果 Mac 尚未安装带 Codex 的官方 ChatGPT，启动器会提供下载入口。安装官方 App 后重新打开启动器即可。 [下载 ChatGPT](https://chatgpt.com/download/)

以后从 **Codex Third Party.app** 打开隔离实例，从原来的 **ChatGPT.app** 打开官方账号。安装新版本的启动器前先退出启动器和隔离实例。

每次启动时，启动器会检查本机官方 ChatGPT.app 的构建版本。发现 OpenAI 签名有效的新版时，会在隔离实例退出后同步程序副本，并保留网关配置、会话和钥匙串记录。同步失败时继续使用现有的已验证副本。

## 使用

1. 在 Finder 打开 `~/Applications/Codex Third Party.app`。
2. 首次使用时填写网关的完整 Base URL 和 API key。成功加载模型后，启动器将这组凭据保存到 macOS 钥匙串。下次打开会填入上次的 Base URL，API key 留空即可复用。切换 Base URL 或更换密钥时，填写要使用的 API key。远程网关使用 HTTPS，本机回环网关也可使用 HTTP。
3. **最大上下文** 可留空，默认给本次启动的所有 Base URL 模型设置 500,000 token。也可以输入实际的上限，例如 `128000` 或 `128K`。ChatGPT 账号模型使用官方目录提供的窗口。
4. 如需阻止 GPT 系列消耗网关额度，勾选 **排除 GPT 系列模型（推荐）**，再点 **加载模型并启动**。切换网关或过滤设置前，先退出隔离实例，再打开启动器。

网关至少需要支持 `GET /models` 与 `POST /responses`（相对 Base URL），并接受 Bearer token。启动器只在钥匙串中保存 API key，并在启动时通过环境变量把会话所需的凭据传给子进程。每个 Base URL 使用独立的 Codex 数据目录和桌面状态，原官方实例可以照常使用。启动器默认将用户主目录标为不加载项目配置，避免官方 `~/.codex/config.toml` 被第三方实例当作项目配置。实际项目目录可按需单独信任。 [网关兼容性](https://learn.chatgpt.com/docs/enterprise/gateway-compatibility)

原生 Computer Use 仍由 Codex Desktop 管理。它需要本机的屏幕录制和辅助功能权限，以及能处理截图和工具调用的模型、兼容的网关。 [Computer Use 设置](https://learn.chatgpt.com/docs/computer-use)

勾选 GPT 排除时，菜单隐藏 GPT 模型，隔离 Codex 改用当前会话的本机 HTTP 代理。代理只监听回环地址。它在转发前检查 Responses 请求的模型 ID，拦截 `gpt-6-luna`、`openai/gpt-6-luna` 等名称，同时保留其他模型的流式响应。适用范围是这次启动配置的网关。隐藏真实模型名称的网关别名仍按请求中的 ID 判断。

开启 GPT 排除后，也可以勾选 **同时登录 ChatGPT 账户**。首次使用时，在浏览器授权同一个 ChatGPT 账号。隔离实例的菜单会标记使用 ChatGPT 套餐的模型，网关模型继续使用 Base URL 和 API Key。官方账号连接使用独立保存的授权。未加前缀的 GPT 请求仍会被拦截。套餐模型受账号资格及当前预览接口能力限制。 [Sign in with ChatGPT](https://developers.openai.com/siwc/token-sharing-open-source) · [预览限制](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations)

套餐模型支持 Codex 的 Web Search，沿用隔离实例的搜索设置。搜索权限取决于模型、账号和工作区策略。 [Web Search](https://developers.openai.com/api/docs/guides/tools-web-search)

支持速度档位的套餐模型会在模型菜单中分别显示「标准」「快速」和「极速」选项。可选档位以账号返回的模型目录为准。快速和极速按 ChatGPT 套餐的对应档位消耗额度。 [Codex 速度说明](https://learn.chatgpt.com/docs/agent-configuration/speed)

### 轮次完成通知

首次启动时允许 **Codex Third Party** 发送系统通知。隔离实例在后台完成一轮后，点击由 **Codex Third Party** 发出的通知会打开该实例中的对应会话。请在隔离实例的 **设置 → 通知** 里关闭「轮次完成通知」，避免同时收到 Codex 自带的通知。隔离实例退出后，启动器的通知会自动清除。网关已有自定义 `notify` 时会继续使用原有设置。

## 模型列表与本地覆盖

启动器支持 OpenAI 模型列表的 `data[].id`，也兼容 Codex `models[]` 目录。网关可在模型条目上附带以下可选扩展字段。 [OpenAI Models API](https://developers.openai.com/api/reference/resources/models/methods/list)

- `supported_apis` 为字符串数组时，只有包含 `"responses"` 的模型会显示在菜单。字段缺省或为 `null` 时保留模型。
- `input_modalities` 可声明 `["text"]` 或 `["text","image"]`。普通模型列表缺少该字段时，启动器按模型 ID 查找 Codex 内置目录，找不到时默认使用文本输入。
- 支持档位发现的网关收到 `Prefer: codex-model-reasoning` 时，可在 `data[]` 的模型条目中返回 Codex 目录格式的 `default_reasoning_level` 和 `supported_reasoning_levels`。默认值必须出现在档位数组里。Launcher 使用同一套 Base URL 和 Key 读取列表，不发送试推理请求。

```json
{
  "id": "example-reasoning-model",
  "object": "model",
  "default_reasoning_level": "high",
  "supported_reasoning_levels": [
    {"effort": "low", "description": "Faster responses"},
    {"effort": "high", "description": "Deeper reasoning"}
  ]
}
```

菜单显示实际请求使用的 model code。

如需隐藏某些前缀或声明网关模型的图片输入和推理档位，第一次启动后，在对应的 `~/.codex-thirdparty/gateways/<profile-id>/` 目录创建 `model-overrides.json`，然后重启第三方实例。可以通过该目录 `config.toml` 中的 `base_url` 找到对应的网关。

```json
{
  "excludePrefixes": ["openai/", "anthropic/"],
  "inputModalities": {
    "example-vision-model": ["text", "image"],
    "example-text-model": ["text"]
  },
  "reasoningEfforts": {
    "example-reasoning-model": {
      "levels": ["low", "high", "max"],
      "defaultEffort": "high"
    }
  }
}
```

只填写实际网关允许通过 Responses 的 `reasoning.effort` 选择的档位。默认值必须在档位列表里。本地配置优先，同名模型的档位会覆盖网关声明。普通 OpenAI 模型列表可以省略档位字段，Launcher 仍会加载模型。Codex 原生目录和 ChatGPT 账户模型可提供自己的档位。

对于 Desktop 默认隐藏的档位，启动器会补充隔离实例的档位可见性。已有 `[desktop]` 的 `enabled-reasoning-efforts` 设置优先。

不要把真实网关配置、模型目录或密钥提交进仓库。

## 构建与验证

从源码构建需要 macOS 14 或更新版本、Xcode Command Line Tools（Swift 5.10 或更新版本）和 Go 1.26 或更新版本。

```sh
swift run GatewayChecks
(cd Proxy && go test ./...)
./scripts/package.sh 1.1.0 arm64
./scripts/package.sh 1.1.0 x86_64
```

本地打包默认输出未签名的测试安装包到 `dist/`。省略架构参数时构建 `arm64`。仅需要应用包时执行 `./scripts/build.sh`。也可以用 `./scripts/install.sh [官方 ChatGPT.app 路径]` 从源码安装。

验证本机官方 App 的签名、首次复制和重复运行时，可以执行 `CODEX_TEST_OFFICIAL_APP=/Applications/ChatGPT.app swift run GatewayChecks`。同时将 `CODEX_TEST_OLDER_OFFICIAL_APP` 指向旧版签名副本，可验证升级和跳过降级。测试使用临时目录。

## 发布

在 GitHub 仓库的 **Settings → Secrets and variables → Actions** 配置以下条目。

| 类型 | 名称 | 内容 |
| --- | --- | --- |
| Variable | `APPLE_DEVELOPER_ID_APPLICATION` | Developer ID Application 签名身份的全名 |
| Variable | `APPLE_DEVELOPER_ID_INSTALLER` | Developer ID Installer 签名身份的全名 |
| Secret | `APPLE_DEVELOPER_ID_P12_BASE64` | 同时包含两个签名证书和私钥的 PKCS#12 文件，Base64 编码 |
| Secret | `APPLE_DEVELOPER_ID_P12_PASSWORD` | PKCS#12 导出密码 |
| Secret | `APPLE_NOTARY_API_KEY_P8_BASE64` | App Store Connect 团队 API 私钥，Base64 编码 |
| Secret | `APPLE_NOTARY_KEY_ID` | App Store Connect API Key ID |
| Secret | `APPLE_NOTARY_ISSUER_ID` | App Store Connect Issuer ID |

推送形如 `v1.1.0` 的 tag 后，`macOS Release` 会编译和测试、签名、公证、附加票据，并把两种架构的安装包及各自的 SHA-256 校验和发布到同一个 GitHub Release。
