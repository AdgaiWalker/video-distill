# 视频蒸馏 video-distill

一条命令，把 Bilibili / YouTube 视频变成带时间戳的文字稿；再配一份四层蒸馏提示词，把文字稿变成能复盘、能自测的学习稿。

**实测**：30 分钟中文课程视频（无字幕），全程 80 秒出稿（RTX 4060，large-v3-turbo，30 倍实时）；3.6 分钟无字幕 Bilibili 视频全程 16 秒（下载 3 秒 + 转写 7 秒，52 段带时间戳）。有字幕的视频更快——直接用字幕，不转写。

## 功能

- **字幕优先**：有官方/AI 字幕就用字幕，没有才本地转写，不浪费算力。
- **本地转写**：faster-whisper，音频不出你的电脑；GPU 自动探测，没有 GPU 自动降级 CPU。
- **可溯源**：每行带 `[mm:ss]` 时间戳；四层蒸馏的每条结论都能跳回原视频核对。
- **不绑平台**：yt-dlp 支持的站点都能下；本地音视频文件也能直接转。

## 用法

```sh
./distill.sh https://www.bilibili.com/video/BV1zZHEeaEwU/
# 产物：out/<日期>-<标题>/{audio.*, transcript.md, meta.json}

./distill.sh ./lecture.mp4          # 本地文件
WHISPER_MODEL=small ./distill.sh <URL>   # CPU 机器用小模型，更快
./distill.sh --help
```

拿到 `transcript.md` 后，把它和 `prompts/four-layer-distill.md` 一起发给你的大模型，得到四层蒸馏稿：

1. **原文层** — 分节摘抄原话，带时间戳
2. **要点层** — 每节一句话
3. **骨架层** — 一条逻辑链
4. **应用层** — 例子 + 5 道自测题（带答案和依据时间戳）

样本：`examples/sample-distill.md`（随机过程第 2 集，30 分钟课程的完整蒸馏）。

## 依赖

- `yt-dlp`、`ffmpeg`（系统包管理器安装）
- Python 3.10+，`pip install faster-whisper`（见 `requirements.txt`）
- 可选 NVIDIA GPU：`pip install nvidia-cublas-cu12 nvidia-cudnn-cu12` 提供 CUDA 库；无 GPU 时自动 CPU int8，建议 `WHISPER_MODEL=small`
- 模型首次运行自动下载（large-v3-turbo 约 1.6GB，small 约 0.5GB）；也可把本地模型目录路径传给 `WHISPER_MODEL`

```sh
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
# 有 NVIDIA GPU 再装 CUDA 库（没有就走 CPU，不用装）：
.venv/bin/pip install nvidia-cublas-cu12 nvidia-cudnn-cu12
```

已有装好 faster-whisper 的 venv / 已下载的模型可直接复用，不必重装重下：

```sh
PYTHON=/path/to/venv/bin/python WHISPER_MODEL=/path/to/large-v3-turbo ./distill.sh <URL>
```

## 配置（环境变量）

| 变量 | 默认 | 说明 |
|---|---|---|
| `WHISPER_MODEL` | `large-v3-turbo` | 模型名或本地路径 |
| `WHISPER_DEVICE` | 自动 | `cuda` / `cpu` |
| `WHISPER_LANG` | `zh` | 语言代码，空 = 自动识别 |
| `OUT_DIR` | `./out` | 产物根目录 |
| `PYTHON` | `.venv/bin/python` 或 `python3` | 指定 Python |

## 速度参考（RTX 4060 8GB，float16，beam 5，VAD 开）

| 模型 | 60 秒音频 | 实时倍速 | 显存 |
|---|---|---|---|
| large-v3-turbo | 3.3 秒 | 18x | 约 2.3GB |
| small | 1.8 秒 | 34x | 约 0.9GB |

## 边界

- 只处理你有权访问的视频；下载与使用遵守源站条款。
- 转写有错字，四层蒸馏模板要求标注纠正、不编造；重要结论回原视频核对时间戳。
- 蒸馏质量取决于你用的大模型；模板与模型无关。

## 许可

MIT，见 `LICENSE`。
