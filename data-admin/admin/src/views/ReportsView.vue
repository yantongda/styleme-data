<template>
  <div>
    <div class="toolbar">
      <h2>统计查看（匿名聚合）</h2>
      <button class="btn" @click="reload">刷新</button>
    </div>

    <p v-if="summary" class="status ok">
      月份 {{ summary.month }} · 事件 {{ summary.event_count }} · 生成 {{ summary.generated_at }}
    </p>

    <h3 style="margin: 12px 0 6px; font-size: 14px;">品类偏好</h3>
    <table v-if="summary">
      <thead><tr><th>品类</th><th>浏览计数</th></tr></thead>
      <tbody>
        <tr v-for="(v, k) in summary.category_prefs" :key="k">
          <td>{{ k }}</td><td>{{ v }}</td>
        </tr>
      </tbody>
    </table>

    <h3 style="margin: 16px 0 6px; font-size: 14px;">设备类别</h3>
    <table v-if="summary">
      <thead><tr><th>设备</th><th>计数</th></tr></thead>
      <tbody>
        <tr v-for="(v, k) in summary.device_categories" :key="k">
          <td>{{ k }}</td><td>{{ v }}</td>
        </tr>
      </tbody>
    </table>

    <p v-if="!summary" class="status">暂无聚合数据（每月 1 日自动生成）</p>
  </div>
</template>

<script setup lang="ts">
import { ref } from 'vue'
import type { GithubRepo } from '../api/github'

const props = defineProps<{ api: GithubRepo }>()

interface Summary {
  month: string
  event_count: number
  generated_at: string
  category_prefs: Record<string, number>
  device_categories: Record<string, number>
}

const summary = ref<Summary | null>(null)

async function reload(): Promise<void> {
  try {
    const data = await props.api.readFile('reports/aggregate/monthly_summary.json')
    if (data !== null) {
      summary.value = JSON.parse(data.text) as Summary
    }
  } catch (err) {
    console.error('load reports failed', err)
  }
}

reload()
</script>
