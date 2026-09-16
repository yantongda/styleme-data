<template>
  <div class="admin-root">
    <!-- 认证栏 -->
    <header class="topbar">
      <h1>StyleMe 数据管理后台</h1>
      <div class="auth" v-if="!connected">
        <input v-model="tokenInput" type="password" placeholder="GitHub Personal Access Token" />
        <input v-model="repoInput" placeholder="owner/styleme-data" />
        <button @click="connect">连接</button>
      </div>
      <div class="auth" v-else>
        <span class="ok">已连接 {{ repo }}</span>
        <button class="ghost" @click="disconnect">断开</button>
      </div>
    </header>

    <!-- 导航 -->
    <nav class="tabs" v-if="connected">
      <button v-for="t in tabs" :key="t.key" :class="{ active: tab === t.key }" @click="tab = t.key">
        {{ t.label }}
      </button>
    </nav>

    <!-- 认证提示 -->
    <div class="welcome" v-if="!connected">
      <p>输入 GitHub Token（仓库读写权限）与仓库名以开始管理数据。</p>
      <p class="tip">Token 仅保存在本地浏览器，请使用最小权限 Token。</p>
    </div>

    <!-- 内容区 -->
    <main v-if="connected">
      <TrendsView v-if="tab === 'trends'" :api="api" />
      <ProductsView v-else-if="tab === 'products'" :api="api" />
      <ModelsView v-else-if="tab === 'models'" :api="api" />
      <ReportsView v-else-if="tab === 'reports'" :api="api" />
    </main>
  </div>
</template>

<script setup lang="ts">
import { ref, computed } from 'vue'
import { GithubRepo } from './api/github'
import TrendsView from './views/TrendsView.vue'
import ProductsView from './views/ProductsView.vue'
import ModelsView from './views/ModelsView.vue'
import ReportsView from './views/ReportsView.vue'

const tabs = [
  { key: 'trends', label: '趋势管理' },
  { key: 'products', label: '商品管理' },
  { key: 'models', label: '模型管理' },
  { key: 'reports', label: '统计查看' }
]

const tokenInput = ref('')
const repoInput = ref(import.meta.env.VITE_GITHUB_REPO ?? '')
const token = ref('')
const repo = computed(() => repoInput.value)
const connected = computed(() => token.value.length > 0)
const tab = ref('trends')
const api = computed<GithubRepo | null>(() => connected.value ? new GithubRepo(token.value, repo.value) : null)

function connect(): void {
  const t = tokenInput.value.trim()
  const r = repoInput.value.trim()
  if (t.length === 0 || r.length === 0) {
    alert('请填写 Token 与仓库名')
    return
  }
  token.value = t
  localStorage.setItem('sm_token', t)
  localStorage.setItem('sm_repo', r)
}

function disconnect(): void {
  token.value = ''
  tokenInput.value = ''
  localStorage.removeItem('sm_token')
  localStorage.removeItem('sm_repo')
}

// 恢复上次会话
const savedToken = localStorage.getItem('sm_token')
const savedRepo = localStorage.getItem('sm_repo')
if (savedToken) {
  token.value = savedToken
  tokenInput.value = savedToken
}
if (savedRepo) {
  repoInput.value = savedRepo
}
</script>

<style>
* { box-sizing: border-box; margin: 0; }
body { font-family: system-ui, -apple-system, sans-serif; background: #f5f5fa; color: #1a1a2e; }
.admin-root { max-width: 960px; margin: 0 auto; padding: 16px; }
.topbar { display: flex; justify-content: space-between; align-items: center; margin-bottom: 16px; flex-wrap: wrap; gap: 8px; }
.topbar h1 { font-size: 20px; }
.auth { display: flex; gap: 8px; align-items: center; flex-wrap: wrap; }
.auth input { padding: 8px; border: 1px solid #ddd; border-radius: 6px; width: 220px; font-size: 13px; }
.auth button, .tabs button { padding: 8px 14px; border: none; border-radius: 6px; background: #6c5ce7; color: #fff; cursor: pointer; font-size: 13px; }
.auth button.ghost { background: #e5e7eb; color: #374151; }
.auth .ok { font-size: 13px; color: #059669; }
.tabs { display: flex; gap: 8px; margin-bottom: 16px; }
.tabs button.active { background: #6c5ce7; }
.welcome { text-align: center; padding: 60px 0; color: #6b7280; }
.welcome .tip { font-size: 12px; margin-top: 8px; color: #9ca3af; }
main { background: #fff; border-radius: 12px; padding: 16px; }
.toolbar { display: flex; justify-content: space-between; align-items: center; margin-bottom: 12px; gap: 8px; flex-wrap: wrap; }
.toolbar h2 { font-size: 16px; }
.btn { padding: 6px 12px; border: none; border-radius: 6px; background: #6c5ce7; color: #fff; cursor: pointer; font-size: 13px; }
.btn:disabled { opacity: 0.5; cursor: not-allowed; }
.btn.danger { background: #dc2626; }
textarea.editor { width: 100%; min-height: 420px; font-family: ui-monospace, monospace; font-size: 12px; padding: 10px; border: 1px solid #ddd; border-radius: 8px; }
.status { font-size: 12px; margin-top: 8px; }
.status.ok { color: #059669; }
.status.err { color: #dc2626; }
table { width: 100%; border-collapse: collapse; font-size: 13px; }
th, td { text-align: left; padding: 8px; border-bottom: 1px solid #f0f0f5; }
th { color: #6b7280; font-weight: 500; }
.row-actions button { margin-right: 6px; padding: 3px 8px; font-size: 12px; border: 1px solid #ddd; border-radius: 4px; background: #fff; cursor: pointer; }
.row-actions button.primary { color: #6c5ce7; border-color: #6c5ce7; }
.row-actions button.danger { color: #dc2626; border-color: #dc2626; }
</style>
