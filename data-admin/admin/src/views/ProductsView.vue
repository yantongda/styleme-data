<template>
  <div>
    <div class="toolbar">
      <h2>商品目录</h2>
      <button class="btn" @click="reload">刷新</button>
    </div>

    <table v-if="rows.length > 0">
      <thead>
        <tr><th>ID</th><th>标题</th><th>品牌</th><th>品类</th><th>价格</th></tr>
      </thead>
      <tbody>
        <tr v-for="row in rows" :key="row.id">
          <td>{{ row.id }}</td>
          <td>{{ row.title }}</td>
          <td>{{ row.brand }}</td>
          <td>{{ row.category }}</td>
          <td>¥{{ row.price }}</td>
        </tr>
      </tbody>
    </table>

    <FileEditor :api="api" path="products/products.json" label="商品 JSON（编辑）" />
  </div>
</template>

<script setup lang="ts">
import { ref } from 'vue'
import type { GithubRepo } from '../api/github'
import FileEditor from '../components/FileEditor.vue'

const props = defineProps<{ api: GithubRepo }>()

interface Row {
  id: string
  title: string
  brand: string
  category: string
  price: number
}

const rows = ref<Row[]>([])

async function reload(): Promise<void> {
  try {
    const data = await props.api.readFile('products/products.json')
    if (data !== null) {
      const parsed = JSON.parse(data.text) as { products: Row[] }
      rows.value = parsed.products ?? []
    }
  } catch (err) {
    console.error('load products failed', err)
  }
}

reload()
</script>
