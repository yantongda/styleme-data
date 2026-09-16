<template>
  <div>
    <div class="toolbar">
      <h2>{{ label }}</h2>
      <div>
        <button class="btn" :disabled="loading" @click="load">刷新</button>
        <button class="btn" :disabled="saving" @click="save">保存（commit）</button>
      </div>
    </div>

    <textarea
      class="editor"
      :value="text"
      :disabled="loading"
      placeholder="加载中..."
      @input="onEdit"
    ></textarea>

    <p v-if="status" class="status" :class="statusType">{{ status }}</p>
  </div>
</template>

<script setup lang="ts">
import { ref } from 'vue'
import type { GithubRepo } from '../api/github'

const props = defineProps<{
  api: GithubRepo
  path: string
  label: string
}>()

const text = ref('')
const sha = ref<string | null>(null)
const loading = ref(false)
const saving = ref(false)
const status = ref('')
const statusType = ref<'ok' | 'err'>('ok')

async function load(): Promise<void> {
  loading.value = true
  status.value = ''
  try {
    const data = await props.api.readFile(props.path)
    if (data === null) {
      text.value = '{}'
      sha.value = null
      status.value = '文件不存在，保存将新建'
    } else {
      text.value = data.text
      sha.value = data.sha
    }
  } catch (err) {
    status.value = String(err)
    statusType.value = 'err'
  } finally {
    loading.value = false
  }
}

function onEdit(e: Event): void {
  text.value = (e.target as HTMLTextAreaElement).value
}

async function save(): Promise<void> {
  // 校验 JSON 合法性
  try {
    JSON.parse(text.value)
  } catch (err) {
    status.value = 'JSON 语法错误：' + String(err)
    statusType.value = 'err'
    return
  }
  saving.value = true
  status.value = ''
  try {
    await props.api.writeFile(props.path, text.value, sha.value, `update ${props.path}`)
    status.value = '已保存并提交 ✓'
    statusType.value = 'ok'
    await load()
  } catch (err) {
    status.value = String(err)
    statusType.value = 'err'
  } finally {
    saving.value = false
  }
}

load()
</script>
