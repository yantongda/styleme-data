// GitHub Contents API 封装（认证：Personal Access Token）
// 读写仓库 JSON 文件（PUT 即 commit）。Token 仅存浏览器 localStorage，不上传第三方。

export interface FileContent {
  sha: string
  content: string // base64
}

export interface CommitResult {
  commit: { sha: string }
  content: { sha: string }
}

export class GithubRepo {
  private token: string
  private repo: string

  constructor(token: string, repo: string) {
    this.token = token
    this.repo = repo
  }

  private headers(): Record<string, string> {
    return {
      'Authorization': `Bearer ${this.token}`,
      'Accept': 'application/vnd.github+json',
      'X-GitHub-Api-Version': '2022-11-28'
    }
  }

  // UTF-8 安全的 base64（btoa 不支持中文）
  private utf8ToBase64(text: string): string {
    const bytes = new TextEncoder().encode(text)
    let bin = ''
    for (const b of bytes) {
      bin += String.fromCharCode(b)
    }
    return btoa(bin)
  }

  private base64ToUtf8(base64: string): string {
    const bin = atob(base64)
    const bytes = new Uint8Array(bin.length)
    for (let i = 0; i < bin.length; i++) {
      bytes[i] = bin.charCodeAt(i)
    }
    return new TextDecoder().decode(bytes)
  }

  // 读取文件；返回 {sha, text}；文件不存在返回 null
  async readFile(path: string): Promise<{ sha: string; text: string } | null> {
    const url = `https://api.github.com/repos/${this.repo}/contents/${path}`
    const resp = await fetch(url, { headers: this.headers() })
    if (resp.status === 404) {
      return null
    }
    if (!resp.ok) {
      throw new Error(`读取失败(${resp.status}): ${await resp.text()}`)
    }
    const data = (await resp.json()) as FileContent
    return { sha: data.sha, text: this.base64ToUtf8(data.content) }
  }

  // 写入文件（新建或更新；更新需传原 sha）
  async writeFile(path: string, text: string, sha: string | null, message: string): Promise<void> {
    const url = `https://api.github.com/repos/${this.repo}/contents/${path}`
    const body: Record<string, string> = {
      message: message,
      content: this.utf8ToBase64(text)
    }
    if (sha !== null && sha !== undefined) {
      body.sha = sha
    }
    const resp = await fetch(url, {
      method: 'PUT',
      headers: this.headers(),
      body: JSON.stringify(body)
    })
    if (!resp.ok) {
      throw new Error(`写入失败(${resp.status}): ${await resp.text()}`)
    }
  }

  // 列出目录
  async listDir(path: string): Promise<Array<{ name: string; path: string; type: string }>> {
    const url = `https://api.github.com/repos/${this.repo}/contents/${path}`
    const resp = await fetch(url, { headers: this.headers() })
    if (resp.status === 404) {
      return []
    }
    if (!resp.ok) {
      throw new Error(`列目录失败(${resp.status})`)
    }
    const data = (await resp.json()) as Array<{ name: string; path: string; type: string }>
    return data
  }
}
