# AI Assistant Setup Guide / AI 助手配置教程

DaySpark's AI assistant lets you create events and todos using natural language. Just type "Meeting with John tomorrow 3pm" and the AI will parse it into a calendar event or todo.
DaySpark 的 AI 助手可以用自然语言创建事件和待办。输入"明天下午 3 点和 John 开会"，AI 会自动解析为日历事件或待办。

---

## Supported Providers / 支持的服务商

DaySpark supports any OpenAI-compatible API:
DaySpark 支持任何 OpenAI 兼容的 API：

| Provider / 服务商 | Base URL |
|----------|----------|
| OpenAI | `https://api.openai.com/v1` |
| DeepSeek | `https://api.deepseek.com/v1` |
| Google Gemini | `https://generativelanguage.googleapis.com/v1beta/openai` |
| Moonshot (Kimi) | `https://api.moonshot.cn/v1` |
| Qwen (Tongyi) | `https://dashscope.aliyuncs.com/compatible-mode/v1` |
| GLM (Zhipu) | `https://open.bigmodel.cn/api/paas/v4` |
| Ollama (local / 本地) | `http://localhost:11434/v1` |
| LM Studio (local / 本地) | `http://localhost:1234/v1` |

## Setup Steps / 配置步骤

1. Open AI configuration: on desktop click the **gear → AI assistant** in the top bar; on a phone open **Me → AI assistant** and tap the tune icon (or the **Configure** button in Proposals mode) / 打开 AI 配置：桌面点击顶栏 **设置齿轮 → AI 助手**；手机打开 **我的 → AI 助手** 后点击右上角配置图标（或提案模式下的 **配置** 按钮）
2. Select your provider (or choose "Custom") / 选择服务商（或选“自定义”）
3. Enter the **Base URL** and **API Key** (for local providers like Ollama, you can enter anything) / 输入 **Base URL** 和 **API Key**（本地模型如 Ollama 可以随意输入）
4. Tap **Detect Models** to auto-discover available models, or enter the model name manually / 点击 **检测模型** 自动发现可用模型，或手动输入模型名称
5. Tap **Save configuration** / 点击 **保存配置**

Saving a configuration turns on **Enable AI assistant** automatically. The shared AI entry is always visible in the desktop top bar and in the header of every top-level phone page (Today, To-dos, Calendar, Me), even before configuration or while the switch is off; opening it leads to the assistant page and its configuration. Turning the switch off only pauses generation and chat and keeps the configuration.
保存配置会自动开启 **启用 AI 助手**。桌面顶栏和手机所有一级页面（今天、待办、日历、我的）页头常驻同一个 AI 入口，未配置或关闭开关时也保留；点击可进入 AI 页与配置。关闭开关只停用生成与对话，配置仍保留。

> Anthropic is not an OpenAI-compatible endpoint, so it is not listed as a preset. Use an OpenAI-compatible gateway for Claude models.
> Anthropic 不是 OpenAI 兼容接口，因此不在预设列表里；使用 Claude 模型请填写 OpenAI 兼容网关。

> Android emulator with a service on the computer's `127.0.0.1`: map the port with `adb reverse tcp:<port> tcp:<port>` (for example `tcp:3425`). The mapping is cleared when adb or the emulator restarts.
> 安卓模拟器访问电脑本机的 `127.0.0.1` 服务时，需要 `adb reverse tcp:<端口> tcp:<端口>`（例如 `tcp:3425`）。adb 或模拟器重启后需重新执行。

When a key is already stored, the form pre-fills the base URL and model; leave **API Key** empty to keep the saved key, or enter a new key to replace it.
已经保存过密钥时，表单会带出 Base URL 和模型；**API Key** 留空表示保留原密钥，填入新密钥则替换。

## Usage / 使用方法

- Open the shared **AI** entry in the desktop top bar or in the header of any top-level phone page; on a phone, **Me → AI assistant** also opens it / 点击桌面顶栏或手机任意一级页面页头的统一 **AI** 入口；手机也可从 **我的 → AI 助手** 打开
- **Chat / 对话** answers questions about your schedule; it does not write records / **对话** 回答日程问题，不写入记录
- **Proposals / 提案** turns a sentence into reviewable items, e.g. "明天下午3点开会"; nothing is written until you confirm / **提案** 把一句话变成可审阅条目，例如“明天下午3点开会”；确认后才会写入

## Tips / 提示

- For local models (Ollama, LM Studio), make sure the model is running before detecting / 本地模型请确保模型正在运行
- Chat history is stored locally on your device / 聊天记录仅存储在本地设备
- You can clear chat history from the chat page menu / 可以从聊天页菜单清除聊天记录
