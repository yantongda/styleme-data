<template>
  <div>
    <div class="toolbar">
      <h2>模型管理</h2>
      <button class="btn" @click="reload">刷新</button>
    </div>

    <table v-if="rows.length > 0">
      <thead>
        <tr><th>类型</th><th>名称</th><th>文件</th><th>大小</th><th>分发</th></tr>
      </thead>
      <tbody>
        <tr v-for="row in rows" :key="row.model_type">
          <td>{{ row.model_type }}</td>
          <td>{{ row.display_name }}</td>
          <td>{{ row.file_name }}</td>
          <td>{{ formatSize(row.file_size_bytes) }}</td>
          <td>
            <a v-if="row.urls && row.urls.cos" :href="row.urls.cos" target="_blank">COS</a>
            <span v-if="row.urls && row.urls.cos && row.urls.release"> / </span>
            <a v-if="row.urls && row.urls.release" :href="row.urls.release" target="_blank">Release</a>
          </td>
        </tr>
      </tbody>
    </table>

    <FileEditor :api="api" path="models/models.json" label="模型清单 JSON（编辑）" />
  </div>
</template>

<script setup lang="ts">
import { ref } from 'vue'
import type { GithubRepo } from '../api/github'
import FileEditor from '../components/FileEditor.vue'

const props = defineProps<{ api: GithubRepo }>()

interface ModelRow {
  model_type: string
  display_name: string
  file_name: string
  file_size_bytes: number
  urls?: { cos?: string; release?: string }
}

const rows = ref<ModelRow[]>([])

function formatSize(bytes: number): string {
  if (!bytes) {
    return '-'
  }
  if (bytes > 1024 * 1024 * 1024) {
    return (bytes / 1024 / 1024 / 1024).toFixed(1) + ' GB'
  }
  return (bytes / 1024 / 1024).toFixed(0) + ' MB'
}

async function reload(): Promise<void> {
  try {
    const data = await props.api.readFile('models/models.json')
    if (data !== null) {
      const parsed = JSON.parse(data.text) as { models: ModelRow[] }
      rows.value = parsed.models ?? []
    }
  } catch (err) {
    console.error('load models failed', err)
  }
}

reload()
</script>
