import { defineConfig } from 'vite'
import vue from '@vitejs/plugin-vue'

// base: 部署到 GitHub Pages 子路径 /styleme-data/admin/
// 本地调试时保持 / 即可（或改用 --base=/ 参数）
export default defineConfig({
  plugins: [vue()],
  base: '/styleme-data/admin/',
  build: {
    outDir: 'dist',
    sourcemap: false
  }
})
