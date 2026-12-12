require("nvchad.configs.lspconfig").defaults()

local servers = {
  "html",
  "cssls",
  "rust_analyzer",
  "clangd",
  "pyright",
  "ts_ls",
  "angularls", -- Angular language server
  -- CMake: cmake-language-server (Mason) trae pygls>=1 incompatible
  -- ("cannot import name LanguageServer"). neocmake = binario nativo
  -- (neocmakelsp), sin Python.
  "neocmake", -- CMake
  -- "kotlin_language_server",  -- Kotlin (configurado aparte abajo)
  "intelephense", -- PHP
  "qmlls", -- QML

  -- Frontend / general
  "jsonls", -- JSON
  "yamlls", -- YAML

  -- Backend nativo / scripting
  "lua_ls", -- Lua (Neovim config)
  "bashls", -- Bash/Shell
  "taplo", -- TOML
  "marksman", -- Markdown
  "dockerls", -- Dockerfile
  "serve_d", -- D language
  "julials", -- Julia
}

vim.lsp.enable(servers)

-- Kotlin: kotlin-language-server 1.3.13 rompia en Neovim 0.11+ con
-- "Expected BEGIN_OBJECT but was BEGIN_ARRAY" en workspace/configuration.
-- Workaround: anunciar que NO soportamos workspace/configuration para que
-- el server no la pida. Si Mason no lo tiene instalado, el verificador
-- (configs.lsp_verify) avisa al arrancar con :MasonInstall.
do
  local ok, cmp_caps = pcall(require, "cmp_nvim_lsp")
  local caps = vim.lsp.protocol.make_client_capabilities()
  if ok and cmp_caps and cmp_caps.default_capabilities then
    caps = cmp_caps.default_capabilities(caps)
  end
  caps.workspace = caps.workspace or {}
  caps.workspace.configuration = false
  vim.lsp.config("kotlin_language_server", { capabilities = caps })
  vim.lsp.enable "kotlin_language_server"
end

-- ts_ls: si el proyecto trae un TypeScript sin tsserver.js (p. ej. TS 7 en
-- ~/.config/opencode), el server local falla en initialize en loop ("Could
-- not find a valid TypeScript installation"). Se fija un tsserver.path
-- valido: el TS empaquetado por Mason (verificado con tsserver.js).
do
  local ts_lib = vim.fn.stdpath "data" .. "/mason/packages/typescript-language-server/node_modules/typescript/lib"
  if vim.uv.fs_stat(ts_lib .. "/tsserver.js") then
    vim.lsp.config("ts_ls", {
      init_options = {
        tsserver = { path = ts_lib },
      },
    })
  end
end

-- QML/JS para ts_ls: el dialecto de imports de QML (.import / import "x.js" as Y)
-- no es ECMAScript y tsserver solo genera ruido TS1005 ("';' expected"). La senal
-- de "proyecto QML" es un .qml/qmldir en el directorio del buffer o en un ancestro
-- (domain/** no tiene .qml hermanos, pero ui/ si) o un .qmlls.ini en un ancestro:
-- la busqueda sube hasta la raiz del repo (.git) y para ahi, asi un .js normal
-- fuera de un proyecto QML conserva ts_ls aunque su repo no traiga package.json.
local function near_qml(path)
  local dir = vim.fn.fnamemodify(path, ":h")
  while dir and dir ~= "" do
    if
      vim.fn.glob(dir .. "/*.qml") ~= ""
      or vim.fn.glob(dir .. "/qmldir") ~= ""
      or vim.uv.fs_stat(dir .. "/.qmlls.ini")
    then
      return true
    end
    if vim.uv.fs_stat(dir .. "/.git") then
      break
    end
    local parent = vim.fn.fnamemodify(dir, ":h")
    if parent == dir then
      break
    end
    dir = parent
  end
  return false
end
do
  vim.api.nvim_create_autocmd("LspAttach", {
    callback = function(args)
      local client = vim.lsp.get_client_by_id(args.data.client_id)
      if not client or client.name ~= "ts_ls" then
        return
      end
      local ft = vim.bo[args.buf].filetype
      if ft ~= "javascript" and ft ~= "javascriptreact" then
        return
      end
      if near_qml(vim.api.nvim_buf_get_name(args.buf)) then
        client:stop()
      end
    end,
  })
end

-- qmlls: respeta QML_IMPORT_PATH del entorno (-E) para que resuelva
-- modulos de sistema (Qt6/KDE: /usr/lib/qt6/qml, org.kde.kwin...).
-- QMLLS_BUILD_DIRS queda por proyecto (direnv o .qmlls.ini con buildDir),
-- no global: un path fijo romperia otros proyectos.
-- IMPORTANTE: usar SIEMPRE el qmlls del sistema (/usr/lib/qt6/bin), que
-- coincide con la version de los modulos instalados. El "qmlls (standalone)"
-- de Mason (0.6) es pre-"export X.Y" en qmldir y suelta falsos positivos del
-- estilo "6.12 is listed as component ... but does not exist" sobre cualquier
-- modulo de Qt >= 6.5.
do
  -- Deteccion dinamica (regla AGENTS.md del repo: sin rutas hardcodeadas):
  -- $QT6_BIN (convencion de scripts/verify.sh de kube-effect), ruta estandar
  -- Linux donde vive el qmlls emparejado con los modulos de sistema, y ultimo
  -- PATH. Se evita el "qmlls (standalone)" de Mason porque su parser es pre-
  -- "export X.Y" y genera falsos positivos sobre modulos de Qt >= 6.5.
  local function qt6(name)
    local cands = { (vim.env.QT6_BIN or "/usr/lib/qt6/bin") .. "/" .. name, vim.fn.exepath(name) }
    for _, c in ipairs(cands) do
      if c and c ~= "" and vim.uv.fs_stat(c) then
        return c
      end
    end
    return name
  end
  local qmls = qt6 "qmlls"
  local qmlint = vim.env.QMLLINT_BIN or qt6 "qmllint"
  local qml_import = vim.env.QML_IMPORT_PATH or ""
  if qml_import == "" then
    qml_import = "/usr/lib/qt6/qml"
  elseif not qml_import:find("/usr/lib/qt6/qml", 1, true) then
    qml_import = "/usr/lib/qt6/qml:" .. qml_import
  end
  vim.lsp.config("qmlls", {
    cmd = function(dispatchers, config)
      local argv = { qmls, "-E" }
      local root = (config and config.root_dir) or vim.fn.getcwd()
      -- stub de typeinfo para org.kde.kwin (no tiene qmldir en disco: upstream
      -- lo enlaza en kwin_wayland con QT_NO_PLUGIN). Si el proyecto lo trae
      -- (p. ej. kube-effect: tools/kwin-stub), entra por -I: qmlls 6.12
      -- desatiende el importPaths del .qmlls.ini cuando el server corre -E
      -- con QML_IMPORT_PATH en el entorno. Ruta computada en runtime: nada
      -- absoluto en el repo.
      local stub = vim.fs.joinpath(root, "tools", "kwin-stub")
      if vim.uv.fs_stat(vim.fs.joinpath(stub, "org", "kde", "kwin", "qmldir")) then
        argv[#argv + 1] = "-I"
        argv[#argv + 1] = stub
      end
      -- Docs Qt offline (paquete qt6-doc): qmlls --doc-dir activa los
      -- "documentation hints" en hover. Sin esto (o sin el paquete),
      -- el hover sobre tipos Qt/C++ vuelve vacio.
      local docdir = "/usr/share/doc/qt6"
      if vim.uv.fs_stat(vim.fs.joinpath(docdir, "qtquick.qch")) then
        argv[#argv + 1] = "--doc-dir"
        argv[#argv + 1] = docdir
      end
      return vim.lsp.rpc.start(argv, dispatchers, {
        cwd = root,
        env = { QML_IMPORT_PATH = qml_import },
      })
    end,
  })

  -- QML/JS: qmlls solo lintea documentos QML (doc.qt.io, 6.12), nunca .js.
  -- qmllint del sistema SI parsea el dialecto (.import / import "x.js" as Y),
  -- asi que se usa como linter externo al abrir/guardar .js de proyecto QML
  -- (near_qml). Sin plugin: diagnostico externo por namespace.
  if qmlint and #qmlint > 0 then
    local ns = vim.api.nvim_create_namespace "qmllint_js"
    vim.api.nvim_create_autocmd({ "BufWritePost", "BufReadPost" }, {
      pattern = "*.js",
      callback = function(args)
        local buf = args.buf
        if not vim.bo[buf].filetype:match "^javascript" then
          return
        end
        local file = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ":p")
        if not near_qml(file) then
          return
        end
        vim.system({ qmlint, "-I", qml_import, file }, { text = true }, function(res)
          vim.schedule(function()
            local out = res
            if not vim.api.nvim_buf_is_valid(buf) then
              return
            end
            local diags = {}
            local raw = (out.stdout or "") .. "\n" .. (out.stderr or "")
            for line in raw:gmatch "[^\n]+" do
              local sev = line:match "^(%w+): "
              local f, l, c, rest
              if sev == "Warning" or sev == "Error" then
                f, l, c, rest = line:match "^%w+: (.*):(%d+):(%d+): (.+)$"
              end
              if f and vim.fs.normalize(f) == vim.fs.normalize(file) then
                local msg = (rest:gsub(" %[%a[%a-]*%]$", ""))
                diags[#diags + 1] = {
                  severity = sev == "Error" and vim.diagnostic.severity.ERROR or vim.diagnostic.severity.WARN,
                  lnum = tonumber(l) - 1,
                  col = tonumber(c) - 1,
                  end_lnum = tonumber(l) - 1,
                  message = msg,
                  source = "qmllint",
                }
              end
            end
            vim.diagnostic.set(ns, buf, diags, {})
          end)
        end)
      end,
    })
  end
end

-- angularls: prefiere el ngserver DEL PROYECTO (node_modules/.bin/ngserver)
-- cuando existe, porque su major coincide con @angular/core del proyecto.
-- El ngserver global de Mason (v22) sobre un proyecto v21 rompe el gd en
-- expresiones de plantillas (isAlertActive, router.url, pipes). Con el
-- binario local, cualquier proyecto Angular usa su propia versión.
do
  vim.lsp.config("angularls", {
    cmd = function(dispatchers, config)
      local fs, uv, fn = vim.fs, vim.uv, vim.fn
      local root_dir = (config and config.root_dir) or fn.getcwd()
      local node_paths = {}
      local project_node = fs.joinpath(root_dir, "node_modules")
      if uv.fs_stat(project_node) then table.insert(node_paths, project_node) end
      local exe = fn.exepath "ngserver"
      if exe and #exe > 0 then
        local real = uv.fs_realpath(exe) or exe
        local candidate = fs.normalize(fs.joinpath(fs.dirname(real), "../../.."))
        if uv.fs_stat(candidate) then table.insert(node_paths, candidate) end
      end
      local ng_probe = table.concat(
        vim
          .iter(node_paths)
          :map(function(p) return fs.joinpath(p, "@angular/language-server/node_modules") end)
          :totable(),
        ","
      )
      local bin = fs.joinpath(project_node, ".bin/ngserver")
      if not uv.fs_stat(bin) then bin = "ngserver" end
      local version = ""
      local ok, content = pcall(fn.readblob, fs.joinpath(root_dir, "package.json"))
      if ok and content then
        local json = vim.json.decode(content) or {}
        local v = ((json.dependencies or {})["@angular/core"])
          or ((json.devDependencies or {})["@angular/core"])
          or ""
        version = v:match "%d+%.%d+%.%d+" or ""
      end
      return vim.lsp.rpc.start({
        bin,
        "--stdio",
        "--tsProbeLocations",
        table.concat(node_paths, ","),
        "--ngProbeLocations",
        ng_probe,
        "--angularCoreVersion",
        version,
      }, dispatchers)
    end,
  })
end

-- NOTA: kotlin-language-server se habilita abajo con workaround
-- workspace.configuration=false (ver bloque kotlin). Si falla, el verificador
-- configs.lsp_verify avisa al arrancar.
-- read :h vim.lsp.config for changing options of lsp servers

-- Verificador de arranque: si falta server/binario de
-- python/c++/kotlin/cmake/java/rust, lo instala solo (:MasonInstall).
-- No rompe el arranque, solo notifica una vez por sesion.
pcall(require, "configs.lsp_verify")
