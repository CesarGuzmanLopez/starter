local options = {
  formatters_by_ft = {
    lua = { "stylua" },
    c = { "clang-format" },
    cpp = { "clang-format" },
    python = { "ruff_format" },
    javascript = { "prettierd" },
    typescript = { "prettierd" },
    angular = { "prettierd" },
    html = { "prettierd" },
    css = { "prettierd" },
    json = { "prettierd" },
    yaml = { "prettierd" },
    markdown = { "prettierd" },
    kotlin = { "ktfmt" },
    java = { "google-java-format" },
    qml = { "qmlformat" },
  },

  formatters = {
    -- qmlformat: hay dos en la maquina (qt5-declarative "1.0" en PATH y el
    -- de qt6-declarative, que reporta 6.x y es el unico que respeta el
    -- IndentWidth=2 del .qmlformat.ini de los repos). Se detecta en runtime
    -- por version, sin rutas fijas: candidatos = PATH (qmlformat, qmlformat6,
    -- qmlformat-qt6) + $QT6_BIN/qmlformat (convencion de kube-effect).
    qmlformat = {
      -- Ver el bloque de resolucion del final: "qmlformat" es solo el valor
      -- inicial; en startup se detecta en ASINCRONO cual binario reporta
      -- 6.x (el de qt6-declarative, unico que respeta el IndentWidth=2 del
      -- .qmlformat.ini) y se sustituye. El de qt5-declarative en PATH dice
      -- "qmlformat 1.0" y formatea a 4 espacios: no sirve aqui.
      command = "qmlformat",
      args = { "-i", "$FILENAME" },
    },
    -- prettierd: los .js de modulos QML usan el dialecto de imports de QML
    -- (.import / import "x.js" as Y) que babel no parsea; esos ficheros los
    -- revisa qmllint (ver lspconfig.lua), no prettier. Se salta el formatter
    -- cuando el buffer contiene lineas ".import ".
    prettierd = {
      -- condition recibe lines como TABLA de lineas, no como string.
      condition = function(_, lines)
        for _, line in ipairs(lines) do
          if line:match("^%.import ") then
            return false
          end
        end
        return true
      end,
    },
  },

  format_on_save = {
    timeout_ms = 500,
    lsp_fallback = true,
  },
}

-- Deteccion no-bloqueante del qmlformat de Qt6 (ver comentario arriba).
-- Candidatos: qmlformat6/qmlformat-qt6 en PATH (convencion KDE), el
-- qmlformat de PATH y $QT6_BIN/qmlformat (convencion de kube-effect).
vim.defer_fn(function()
  local cands = {}
  for _, n in ipairs { "qmlformat6", "qmlformat-qt6", "qmlformat" } do
    local e = vim.fn.exepath(n)
    if e ~= "" then
      cands[#cands + 1] = e
    end
  end
  if vim.env.QT6_BIN then
    cands[#cands + 1] = vim.env.QT6_BIN .. "/qmlformat"
  end
  for _, c in ipairs(cands) do
    vim.system({ c, "--version" }, { text = true }, function(res)
      if res and res.stdout and res.stdout:match("6%.%d") then
        vim.schedule(function()
          local ok, conform = pcall(require, "conform")
          if ok and conform.formatters and conform.formatters.qmlformat then
            conform.formatters.qmlformat.command = c
          end
        end)
      end
    end)
  end
end, 200)

return options
