<template>
  <div>
    <div class="toolbar">
      <h2>趋势数据</h2>
      <select :value="currentPath" @change="switchFile">
        <option v-for="f in files" :key="f" :value="f">{{ f }}</option>
      </select>
    </div>
    <FileEditor v-if="currentPath" :api="api" :path="currentPath" label="趋势 JSON" />
  </div>
</template>

<script setup lang="ts">
import { ref, onMounted } from 'vue'
import type { GithubRepo } from '../api/github'
import FileEditor from '../components/FileEditor.vue'

const props = defineProps<{ api: GithubRepo }>()

const files = ref<string[]>([])
const currentPath = ref('')

onMounted(async () => {
  try {
    const dirs = await props.api.listDir('trends')
    const years = dirs.filter((d) => d.type === 'dir').map((d) => d.name).sort().reverse()
    if (years.length === 0) {
      return
    }
    const latest = await props.api.listDir(`trends/${years[0]}`)
    files.value = latest
      .filter((f) => f.name.endsWith('.json'))
      .sort()
      .reverse()
      .map((f) => f.path)
    if (files.value.length > 0) {
      currentPath.value = files.value[0]
    }
  } catch (err) {
    console.error('list trends failed', err)
  }
})

function switchFile(e: Event): void {
  currentPath.value = (e.target as HTMLSelectElement).value
}
</script>
