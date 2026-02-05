# xi-ai.cn 服务商配置指南

## 概览

xi-ai.cn 是一个提供 OpenAI 兼容 API 的中文 AI 服务商，支持 GPT-4o-mini 等主流模型。

## 基础配置

### 方式一：使用 `/connect` 命令

```bash
# 运行连接命令
/connect

# 搜索 xi-ai.cn
# 输入 API 密钥：sk-T9UWQ5rEhdvvqBeuBb0a16E82bF740Cf8cA3Ce3c53C7A68c
```

### 方式二：配置文件方式

编辑 `~/.config/opencode/opencode.json`：

```json
{
  "$schema": "https://opencode.ai/config.json",
  "provider": {
    "xi-ai-cn": {
      "npm": "@ai-sdk/openai-compatible",
      "name": "xi-ai.cn",
      "options": {
        "baseURL": "https://api.xi-ai.cn/v1",
        "headers": {
          "Content-Type": "application/json"
        }
      },
      "models": {
        "gpt-4o-mini": {
          "name": "GPT-4o Mini",
          "limit": {
            "context": 128000,
            "output": 16384
          }
        },
        "gpt-4o": {
          "name": "GPT-4o",
          "limit": {
            "context": 128000,
            "output": 4096
          }
        }
      }
    }
  }
}
```

### 方式三：环境变量方式

```bash
# 设置 API 密钥
export XI_AI_CN_API_KEY="sk-T9UWQ5rEhdvvqBeuBb0a16E82bF740Cf8cA3Ce3c53C7A68c"

# 设置自定义基础 URL（可选）
export XI_AI_CN_BASE_URL="https://api.xi-ai.cn/v1"

# 运行 OpenCode
opencode
```

## curl 命令示例

### 基础聊天完成

```bash
curl https://api.xi-ai.cn/v1/chat/completions \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer sk-T9UWQ5rEhdvvqBeuBb0a16E82bF740Cf8cA3Ce3c53C7A68c" \
  -d '{
    "model": "gpt-4o-mini",
    "stream": false,
    "messages": [
      {
        "role": "system",
        "content": "You are a helpful assistant."
      },
      {
        "role": "user",
        "content": "Hello!"
      }
    ]
  }'
```

### 流式响应

```bash
curl https://api.xi-ai.cn/v1/chat/completions \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer sk-T9UWQ5rEhdvvqBeuBb0a16E82bF740Cf8cA3Ce3c53C7A68c" \
  -d '{
    "model": "gpt-4o-mini",
    "stream": true,
    "messages": [
      {
        "role": "system",
        "content": "You are a helpful assistant."
      },
      {
        "role": "user",
        "content": "Hello!"
      }
    ]
  }'
```

### 带参数的请求

```bash
curl https://api.xi-ai.cn/v1/chat/completions \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer sk-T9UWQ5rEhdvvqBeuBb0a16E82bF740Cf8cA3Ce3c53C7A68c" \
  -d '{
    "model": "gpt-4o-mini",
    "stream": false,
    "max_tokens": 1000,
    "temperature": 0.7,
    "messages": [
      {
        "role": "system",
        "content": "You are a helpful assistant."
      },
      {
        "role": "user",
        "content": "Hello!"
      }
    ]
  }'
```

## 支持的模型

| 模型 ID | 显示名称 | 上下文长度 | 最大输出 |
|----------|---------|------------|----------|
| gpt-4o-mini | GPT-4o Mini | 128000 | 16384 |
| gpt-4o | GPT-4o | 128000 | 4096 |

## 配置参数说明

| 参数 | 类型 | 必填 | 默认值 | 说明 |
|------|------|--------|--------|------|
| model | string | 是 | 模型 ID |
| messages | array | 是 | 对话消息列表 |
| stream | boolean | 否 | false | 是否流式返回 |
| max_tokens | integer | 否 | null | 最大输出 tokens |
| temperature | number | 否 | 1.0 | 随机性（0-2） |
| top_p | number | 否 | 1.0 | 核采样概率 |

## OpenCode 集成步骤

### 1. 使用 /connect 命令（推荐）

```bash
# 在 OpenCode 中运行
/connect

# 搜索 "xi-ai-cn" 或 "xi-ai"
# 输入你的 API 密钥
```

### 2. 验证配置

```bash
# 查看可用模型
/models

# 选择 gpt-4o-mini 或其他模型
```

### 3. 测试对话

在 OpenCode 中直接对话，系统会自动调用 xi-ai.cn 的 API。

## 高级配置

### 自定义超时

```json
{
  "provider": {
    "xi-ai-cn": {
      "options": {
        "baseURL": "https://api.xi-ai.cn/v1",
        "timeout": 30000,  // 30 秒超时
        "maxRetries": 3     // 最大重试次数
      }
    }
  }
}
```

### 请求头自定义

```json
{
  "provider": {
    "xi-ai-cn": {
      "options": {
        "headers": {
          "Content-Type": "application/json",
          "X-Custom-Header": "value",
          "X-Request-ID": "req-123"
        }
      }
    }
  }
}
```

## 错误处理

### 常见错误码

| 状态码 | 错误 | 解决方案 |
|--------|------|--------|
| 401 | Unauthorized | 检查 API 密钥是否正确 |
| 429 | Too Many Requests | 降低请求频率或升级套餐 |
| 500 | Internal Server Error | 稍后重试或联系客服 |

### 重试机制

```bash
# 带重试的 curl 示例
for i in {1..3}; do
  response=$(curl -s -w "%{http_code}" https://api.xi-ai.cn/v1/chat/completions \
    -H "Content-Type: application/json" \
    -H "Authorization: Bearer sk-T9UWQ5rEhdvvqBeuBb0a16E82bF740Cf8cA3Ce3c53C7A68c" \
    -d '{"model":"gpt-4o-mini","messages":[{"role":"user","content":"Hello"}]}')
  
  if [ "$response" = "200" ]; then
    echo "请求成功"
    break
  else
    echo "请求失败，状态码: $response，重试 $i/3"
    sleep 2
  fi
done
```

## 脚本集成

### Bash 函数封装

```bash
# 添加到 ~/.bashrc 或 ~/.zshrc
xi_ai_chat() {
  local message="$1"
  local model="${2:-gpt-4o-mini}"
  
  curl -s https://api.xi-ai.cn/v1/chat/completions \
    -H "Content-Type: application/json" \
    -H "Authorization: Bearer sk-T9UWQ5rEhdvvqBeuBb0a16E82bF740Cf8cA3Ce3c53C7A68c" \
    -d "{
      \"model\": \"$model\",
      \"stream\": false,
      \"messages\": [
        {\"role\": \"user\", \"content\": \"$message\"}
      ]
    }" | jq -r '.choices[0].message.content'
}

# 使用示例
xi_ai_chat "你好，世界！" "gpt-4o"
xi_ai_chat "What is AI?" "gpt-4o-mini"
```

### Python 集成

```python
import requests
import json

def xi_ai_chat(message, model="gpt-4o-mini"):
    url = "https://api.xi-ai.cn/v1/chat/completions"
    headers = {
        "Content-Type": "application/json",
        "Authorization": "Bearer sk-T9UWQ5rEhdvvqBeuBb0a16E82bF740Cf8cA3Ce3c53C7A68c"
    }
    
    data = {
        "model": model,
        "stream": False,
        "messages": [
            {"role": "system", "content": "You are a helpful assistant."},
            {"role": "user", "content": message}
        ]
    }
    
    response = requests.post(url, headers=headers, json=data)
    return response.json()

# 使用示例
result = xi_ai_chat("Hello!")
print(result['choices'][0]['message']['content'])
```

## 配置文件示例仓库

```
opencode-providers/
├── xi-ai-cn.json
├── README.md
└── scripts/
    ├── install.sh
    └── test.sh
```

### xi-ai-cn.json

```json
{
  "$schema": "https://opencode.ai/config.json",
  "provider": {
    "xi-ai-cn": {
      "npm": "@ai-sdk/openai-compatible",
      "name": "xi-ai.cn",
      "options": {
        "baseURL": "https://api.xi-ai.cn/v1",
        "timeout": 30000,
        "maxRetries": 3,
        "headers": {
          "Content-Type": "application/json",
          "User-Agent": "OpenCode/1.0"
        }
      },
      "models": {
        "gpt-4o-mini": {
          "name": "GPT-4o Mini",
          "limit": {
            "context": 128000,
            "output": 16384
          }
        },
        "gpt-4o": {
          "name": "GPT-4o",
          "limit": {
            "context": 128000,
            "output": 4096
          }
        }
      }
    }
  }
}
```

## 监控和调试

### 日志记录

```bash
# 详细日志的 curl
curl -v https://api.xi-ai.cn/v1/chat/completions \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer sk-T9UWQ5rEhdvvqBeuBb0a16E82bF740Cf8cA3Ce3c53C7A68c" \
  -d '{...}' 2>&1 | tee xi-ai-request.log
```

### 性能测试

```bash
# 测试响应时间
start_time=$(date +%s%N)
curl -s https://api.xi-ai.cn/v1/chat/completions \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer sk-T9UWQ5rEhdvvqBeuBb0a16E82bF740Cf8cA3Ce3c53C7A68c" \
  -d '{"model":"gpt-4o-mini","messages":[{"role":"user","content":"Hello"}]}'
end_time=$(date +%s%N)

latency=$((($end_time - $start_time) / 1000000))
echo "响应延迟: ${latency}ms"
```

## 常见问题

### Q: 如何获取 API 密钥？
A: 访问 xi-ai.cn 官网，注册账户后在控制台生成密钥。

### Q: 支持流式输出吗？
A: 支持，设置 `"stream": true` 即可。

### Q: 如何处理长对话？
A: GPT-4o-mini 支持 128K 上下文，适合长对话。

### Q: 请求频率限制是多少？
A: 请查看 xi-ai.cn 官网文档，或在遇到 429 错误时降低频率。

### Q: 如何配置代理？
A: 通过环境变量或配置文件的 `baseURL` 设置代理端点。

---

💡 **最佳实践**：
1. 使用环境变量存储敏感信息
2. 实现适当的重试机制
3. 监控 API 使用量和成本
4. 使用适当的模型选择策略（成本vs性能）
5. 实现优雅的错误处理