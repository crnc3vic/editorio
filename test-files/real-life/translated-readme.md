# 笔记日历 · Tidepool

[English](readme.md) | **简体中文** | [日本語](readme.ja.md) | [한국어](readme.ko.md) | [العربية](readme.ar.md)

> 一个把笔记文件夹变成日历的小工具。

## 安装

```bash
brew install tidepool   # 需要 macOS 14 或更高版本
```

## 使用方法

1. 打开终端，运行`tidepool ~/笔记`。
2. 在**“设置”**中选择语言（默认为中文）。
3. 完成！🎉

| 选项 | 默认值 | 说明 |
|:--|:-:|:--|
| `--month` | 本月 | 要显示的月份，例如：`2026-03` |
| `--format` | `text` | 输出格式：`text`、`json`、`html` |

**注意：**第二版更改了设置文件的格式。请先阅读[配置](#配置)一节。

## 配置

配置文件位于`~/.tidepool.toml`，使用UTF-8编码。

## 许可证

MIT许可证。详见[LICENSE](LICENSE)。
