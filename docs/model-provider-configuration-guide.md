# OpenCode 新增模型服务商配置指南

## 概览

OpenCode 支持超过 75+ 种 LLM 服务商，并兼容本地模型。要增加新的服务商，你需要：

1. 使用 `/connect` 命令添加服务商的 API 密钥
2. 在 OpenCode 配置文件中配置服务商

## 认证信息存储

通过 `/connect` 添加的 API 密钥存储在：
```
~/.local/share/opencode/auth.json
```

## 基础配置文件

服务商配置通过 `~/.config/opencode/opencode.json` 中的 `provider` 段进行自定义：

```json
{
  "$schema": "https://opencode.ai/config.json",
  "provider": {
    "provider-id": {
      "options": {
        "baseURL": "https://api.provider.com/v1"
      }
    }
  }
}
```

## 通用配置项

| 配置项 | 类型 | 必填 | 说明 | 示例 |
|--------|------|--------|------|
| `baseURL` | string | 否 | 自定义 API 基础 URL | `"https://api.example.com/v1"` |
| `region` | string | 否 | 服务区域 | `"us-east-1"` |
| `profile` | string | 否 | 使用的认证档案 | `"my-profile"` |
| `endpoint` | string | 否 | 自定义端点（AWS 专用） | `"https://custom.endpoint.com"` |
| `headers` | object | 否 | 自定义 HTTP 头 | `{"Authorization": "Bearer xxx"}` |
| `models` | object | 否 | 自定义模型列表 | 见下文模型配置 |
| `npm` | string | 否 | 使用的 npm 包 | `"@ai-sdk/openai-compatible"` |

## 自定义服务商配置

### 方式一：基础 API 兼容

适用于 OpenAI 兼容格式：

```json
{
  "$schema": "https://opencode.ai/config.json",
  "provider": {
    "my-provider": {
      "npm": "@ai-sdk/openai-compatible",
      "name": "我的服务商",
      "options": {
        "baseURL": "https://api.myprovider.com/v1",
        "headers": {
          "Authorization": "Bearer ${MY_API_KEY}",
          "Custom-Header": "value"
        }
      },
      "models": {
        "my-model-v1": {
          "name": "My Model v1",
          "limit": {
            "context": 32768,
            "output": 8192
          }
        }
      }
    }
  }
}
```

### 方式二：使用特定 npm 包

如果服务商有专门的 npm 包：

```json
{
  "$schema": "https://opencode.ai/config.json",
  "provider": {
    "my-provider": {
      "npm": "@ai-sdk/my-provider",
      "name": "我的服务商",
      "options": {
        "apiKey": "${MY_API_KEY}"
      }
    }
  }
}
```

## 模型配置详解

在 `models` 对象中，每个模型支持以下配置：

```json
{
  "models": {
    "model-id": {
      "id": "actual-model-id-or-arn",  // 对于 AWS Bedrock 等服务商需要真实 ARN
      "name": "显示名称",
      "limit": {
        "context": 32768,   // 上下文窗口大小
        "output": 8192      // 输出 token 限制
      }
    }
  }
}
```

## 常见服务商类型

### 1. 云端 API 服务商

- 需要设置 API 密钥
- 可能需要设置区域、项目等参数
- 通常需要设置 `baseURL`

示例：
```json
{
  "provider": {
    "my-cloud": {
      "options": {
        "baseURL": "https://api.mycloud.com/v1",
        "apiKey": "${MY_API_KEY}",
        "region": "us-east-1"
      }
    }
  }
}
```

### 2. 本地模型服务商

适用于 Ollama、LM Studio、llama.cpp：

```json
{
  "provider": {
    "ollama-local": {
      "npm": "@ai-sdk/openai-compatible",
      "name": "Ollama (本地)",
      "options": {
        "baseURL": "http://localhost:11434/v1"
      },
      "models": {
        "llama3": {
          "name": "Llama 3 (本地)"
        }
      }
    }
  }
}
```

### 3. 代理/网关服务商

适用于 Cloudflare AI Gateway、Helicone 等：

```json
{
  "provider": {
    "my-gateway": {
      "options": {
        "baseURL": "https://gateway.example.com",
        "headers": {
          "Gateway-Key": "${GATEWAY_API_KEY}",
          "Custom-Header": "value"
        }
      },
      "models": {
        "upstream/model": {
          "name": "上游模型"
        }
      }
    }
  }
}
```

### 4. AWS 系列（如 Bedrock）

特殊配置：

```json
{
  "provider": {
    "amazon-bedrock": {
      "options": {
        "region": "us-east-1",
        "profile": "my-aws-profile",
        "endpoint": "https://bedrock-runtime.us-east-1.vpce-xxx.amazonaws.com"
      },
      "models": {
        "anthropic-claude-sonnet-4.5": {
          "id": "arn:aws:bedrock:us-east-1:xxx:application-inference-profile/yyy"
        }
      }
    }
  }
}
```

## 环境变量支持

除了配置文件，也支持环境变量：

```bash
# 基础 API 密钥
export MY_PROVIDER_API_KEY="your-api-key"

# AWS Bedrock 专用
export AWS_ACCESS_KEY_ID="xxx"
export AWS_SECRET_ACCESS_KEY="yyy"
export AWS_PROFILE="my-profile"
export AWS_REGION="us-east-1"

# Google Vertex AI 专用
export GOOGLE_APPLICATION_CREDENTIALS="/path/to/service-account.json"
export GOOGLE_CLOUD_PROJECT="your-project-id"

# 通用自定义配置
export MY_PROVIDER_BASE_URL="https://custom.api.com/v1"
```

## 高级功能

### 自定义 HTTP 头

用于缓存、用户跟踪、会话管理：

```json
{
  "options": {
    "headers": {
      "Cache-Enabled": "true",
      "User-Id": "my-user-id",
      "Session-Id": "session-123",
      "Custom-Property": "value"
    }
  }
}
```

### 模型限制配置

```json
{
  "models": {
    "my-model": {
      "name": "我的模型",
      "limit": {
        "context": 32768,
        "output": 8192,
        "rate": {
          "requests": 100,
          "tokens": 1000000,
          "window": "1m"
        }
      }
    }
  }
}
```

## 添加步骤总结

1. **获取 API 密钥**：在服务商控制台生成 API 密钥
2. **运行连接命令**：`/connect` → 搜索你的服务商 → 输入密钥
3. **配置文件设置**（可选）：
   - 编辑 `~/.config/opencode/opencode.json`
   - 添加服务商配置
4. **设置环境变量**（可选）：
   - 设置所需的环境变量
5. **验证模型**：
   - 运行 `/models` 命令
   - 选择你的模型进行测试

## 常见问题

### Q: 如何验证配置是否生效？
A: 运行 `/models` 命令，查看你的模型是否出现在列表中。

### Q: 支持哪些认证方式？
A: API 密钥、OAuth、AWS Profile、服务账户 JSON 等。

### Q: 如何处理本地模型？
A: 设置 `baseURL` 为本地端点，通常为 `http://localhost:端口/v1`。

### Q: 配置优先级？
A: 环境变量 > 配置文件 > 默认值。

### Q: 如何调试连接问题？
A: 检查：
- API 密钥是否正确
- 网络连接是否正常
- `baseURL` 是否可访问
- 服务商是否有特殊的认证头要求

## 示例模板仓库

完整的配置示例仓库：
```
opencode-examples/
├── providers/
│   ├── custom-cloud.json
│   ├── local-ollama.json
│   └── aws-bedrock.json
└── README.md
```

## 参考

- [OpenCode 官方文档](https://opencode.ai/docs/providers/)
- [AI SDK 文档](https://ai-sdk.dev/)
- [Models.dev](https://models.dev/)
- [OpenCode 配置](https://opencode.ai/docs/config/)

---

💡 **提示**：如果遇到不支持的格式或特殊情况，建议先使用 `@ai-sdk/openai-compatible` 包作为临时方案，然后向 OpenCode 提交 PR 添加官方支持。