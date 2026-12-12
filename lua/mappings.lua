require "nvchad.mappings"

-- <leader>e queda como prefijo: ey=Yazi, ee=explorer izquierdo.
pcall(vim.keymap.del, "n", "<leader>e")
-- Exploracion movida de NvChad (ff/fw/fb) a <leader>e*.
pcall(vim.keymap.del, "n", "<leader>ff")
pcall(vim.keymap.del, "n", "<leader>fw")
pcall(vim.keymap.del, "n", "<leader>fb")

-- add yours here

local map = vim.keymap.set

------------------------------
-- Comando :Q para cerrar pestaña / salir
------------------------------
-- :Q  → cierra la pestaña actual. Si es la ultima, cierra Neovim.
vim.api.nvim_create_user_command("Q", function(opts)
  -- Contar buffers listados (los que realmente importan)
  local bufs = vim.api.nvim_list_bufs()
  local listed = 0
  for _, buf in ipairs(bufs) do
    if vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].buflisted then
      listed = listed + 1
    end
  end

  if listed <= 1 then
    -- Ultimo buffer: salir de Neovim
    vim.cmd("q" .. (opts.bang and "!" or ""))
  else
    -- Cerrar solo el buffer actual (bdelete cierra split/pestania si era el unico)
    vim.cmd("bdelete" .. (opts.bang and "!" or ""))
  end
end, {
  bang = true,
  desc = "Close current buffer (or quit if last). :Q! forces discard.",
})
-- :q cierra solo el buffer actual (= :Q); :qa sigue saliendo de todo.
-- Solo expande cuando la linea es exactamente `q`: no toca :qa, :g//q, :cq, etc.
vim.cmd([[cabbrev q <c-r>=(getcmdtype()==':' && getcmdline()=='q' ? 'Q' : 'q')<CR>]])

map("n", ";", ":", { desc = "CMD enter command mode" })
map("i", "jk", "<ESC>")

-- map({ "n", "i", "v" }, "<C-s>", "<cmd> w <cr>")

-------------------------------
-- Telescope git (safe wrappers)
-------------------------------
local telescope_ok, telescope = pcall(require, "telescope.builtin")
if telescope_ok then
  local function in_git_repo(fn)
    return function()
      local root = vim.fn.system("git rev-parse --show-toplevel 2>/dev/null"):gsub("\n", "")
      if vim.v.shell_error ~= 0 then
        vim.notify("Not a git repository", vim.log.levels.WARN)
        return
      end
      fn({ cwd = root })
    end
  end

  map("n", "<leader>gt", in_git_repo(telescope.git_status), { desc = "Telescope git status" })
  map("n", "<leader>cm", in_git_repo(telescope.git_commits), { desc = "Telescope git commits" })

  -- Exploracion (movida de ff/fw/fb): buffers, difusa, por nombre de archivo.
  -- Raiz del proyecto (git) con fallback a cwd; excluye .git y node_modules.
  local function project_root()
    local root = vim.fn.system("git rev-parse --show-toplevel 2>/dev/null"):gsub("\n", "")
    if vim.v.shell_error ~= 0 or root == "" then
      return vim.fn.getcwd()
    end
    return root
  end
  local ignore = { ".git/", "node_modules/" }
  map("n", "<leader>eb", telescope.buffers, { desc = "Buffers abiertos" })
  map("n", "<leader>ef", function()
    telescope.live_grep({ cwd = project_root(), file_ignore_patterns = ignore })
  end, { desc = "Búsqueda difusa (texto, proyecto)" })
  map("n", "<leader>ew", function()
    telescope.find_files({ cwd = project_root(), hidden = true, file_ignore_patterns = ignore })
  end, { desc = "Buscar por nombre de archivo (proyecto)" })
  -- Recientes: fuera de NvimTree. Dentro del árbol <leader>er sigue siendo
  -- renombrar (buffer-local en nvimtree.lua).
  map("n", "<leader>er", telescope.oldfiles, { desc = "Archivos recientes" })
end

-------------------------------
-- Debugging (nvim-dap)
-------------------------------
local dap_ok, dap = pcall(require, "dap")
if dap_ok then
  -- Breakpoints
  map("n", "<leader>db", function() dap.toggle_breakpoint() end, { desc = "DAP toggle breakpoint" })
  map("n", "<leader>dB", function() dap.set_breakpoint(vim.fn.input "Condition: ") end, { desc = "DAP conditional breakpoint" })
  map("n", "<leader>dC", function() dap.clear_breakpoints() end, { desc = "DAP clear breakpoints" })

  -- Continue / step
  map("n", "<leader>dc", function() dap.continue() end, { desc = "DAP continue" })
  map("n", "<leader>dn", function() dap.step_over() end, { desc = "DAP step over" })
  map("n", "<leader>di", function() dap.step_into() end, { desc = "DAP step into" })
  map("n", "<leader>do", function() dap.step_out() end, { desc = "DAP step out" })

  -- REPL
  map("n", "<leader>dr", function() dap.repl.toggle() end, { desc = "DAP toggle REPL" })
  map("n", "<leader>dl", function() dap.run_last() end, { desc = "DAP run last" })

  -- Terminate
  map("n", "<leader>dt", function() dap.terminate() end, { desc = "DAP terminate" })
end

-- DAP UI
local dapui_ok, dapui = pcall(require, "dapui")
if dapui_ok then
  map("n", "<leader>du", function() dapui.toggle() end, { desc = "DAP toggle UI" })
end

-------------------------------
-- Linting (nvim-lint)
-------------------------------
map("n", "<leader>ll", function()
  -- cwd = dir del archivo: el lint por stdin (eslint_d) resuelve su config
  -- desde el cwd, no desde el archivo; con nvim abierto en la raíz del
  -- monorepo el .eslintrc del front no se encontraba y el .ts se parseaba
  -- como JS ("Parsing error: The keyword 'import' is reserved").
  require("lint").try_lint(nil, { cwd = vim.fn.expand("%:p:h") })
end, { desc = "Lint current buffer" })

-------------------------------
-- Navegar a definición con fallback a texto del proyecto
-------------------------------
-- gd primero vía LSP; si ningún servidor responde con ubicaciones y el cursor
-- está sobre un string 'algo.clave' (típico de claves i18n en cualquier
-- lenguaje: 'alert.call_911', "menu.emergency"...), busca el texto en el
-- proyecto. Los strings literales no tienen definición para ningún LSP.
-- Si el proyecto trae src/i18n/diccionario.ts se busca ahí directo;
-- si no, grep repo-wide (ripgrep, respeta .gitignore).
local function raiz_proyecto()
  local dir = vim.fn.expand("%:p:h")
  local git = vim.fn.systemlist("git -C " .. vim.fn.shellescape(dir) .. " rev-parse --show-toplevel")[1]
  if vim.v.shell_error == 0 and git and git ~= "" then return git end
  return vim.fn.getcwd()
end

local function diccionario_i18n()
  local dir = vim.fn.expand("%:p:h")
  for _ = 1, 8 do
    local cand = dir .. "/src/i18n/diccionario.ts"
    if vim.uv.fs_stat(cand) then return cand end
    local parent = vim.fn.fnamemodify(dir, ":h")
    if parent == dir then break end
    dir = parent
  end
  return nil
end

local function buscar_clave_proyecto()
  local cword = vim.fn.expand("<cWORD>")
  local stripped = cword:gsub("^['\"]", ""):gsub("['\"]$", "")
  if stripped == cword then return false end -- no era string entre comillas
  local key = stripped:gsub("[,;]+$", "")
  if not key:match("^[%w_]+%.[%w_.%-/]+$") then return false end
  local dict = diccionario_i18n()
  local ok, telescope = pcall(require, "telescope.builtin")
  if ok then
    if dict then
      telescope.live_grep({ search_dirs = { vim.fn.fnamemodify(dict, ":h") }, default_text = key })
    else
      telescope.live_grep({
        search_dirs = { raiz_proyecto() },
        default_text = key,
        additional_args = { "--fixed-strings" },
      })
    end
    return true
  end
  if vim.fn.executable("rg") == 1 then
    local raiz = dict and vim.fn.fnamemodify(dict, ":h") or raiz_proyecto()
    local out = vim.fn.systemlist({ "rg", "--vimgrep", "--fixed-strings", "--smart-case", key, raiz })
    if vim.v.shell_error ~= 0 or #out == 0 then
      vim.notify("Sin resultados para '" .. key .. "'", vim.log.levels.INFO)
      return true
    end
    local items = {}
    for _, l in ipairs(out) do
      local f, ln, col, txt = l:match("^(.-):(%d+):(%d+):(.*)$")
      if f then
        items[#items + 1] = { filename = f, lnum = tonumber(ln), col = tonumber(col), text = txt }
      end
    end
    vim.fn.setqflist({}, " ", { title = "Texto '" .. key .. "'", items = items })
    vim.cmd("copen")
    return true
  end
  vim.notify("Instala telescope o ripgrep para buscar texto", vim.log.levels.WARN)
  return true
end

-- QML/JS: `Alias.miembro` donde Alias viene de `import "..." as Alias`
-- (QML) o `.import "..." as Alias` (JS con dialecto QML). qmlls 6.12 no
-- resuelve definiciones dentro de .js importados y ts_ls esta desenganchado
-- a proposito en proyectos QML, asi que se resuelve a mano: se busca el
-- import del alias en el buffer, se abre el .js y se salta a
-- `function miembro` (o se muestra quickfix con las coincidencias).
-- Definiciones de `name` en un fichero: function, declaracion con `=`,
-- clave de objeto/enum con `:` (p. ej. `Cylinder: 1`), id/propiedad QML.
-- Si no hay definicion, devuelve menciones (tope 20) para quickfix.
local function buscar_def_en_archivo(file, name)
  if vim.fn.filereadable(file) == 0 then return {} end
  local pat = name:gsub("(%W)", "%%%1")
  local hits, rest = {}, {}
  for i, l in ipairs(vim.fn.readfile(file)) do
    if l:match("^%s*function%s+" .. pat .. "%s*%(")
      or l:match("^%s*%a[%w_]*%s+" .. pat .. "%s*=")
      or l:match("^%s*" .. pat .. "%s*[:=]")
      or l:match("^%s*id%s*:%s*" .. pat .. "%s*$")
      or l:match("^%s*property%s+%a[%w_]*%s+" .. pat .. "%s*[:={;]") then
      hits[#hits + 1] = { filename = file, lnum = i, col = (l:find(name, 1, true) or 1), text = l }
    elseif l:find(name, 1, true) and #rest < 20 then
      rest[#rest + 1] = { filename = file, lnum = i, col = (l:find(name, 1, true) or 1), text = l }
    end
  end
  if #hits > 0 then return hits end
  return rest
end

local function buscar_js_importado(bufnr)
  local ft = vim.bo[bufnr].filetype
  if ft ~= "qml" and not ft:match("^javascript") then return false end
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  local bufline = vim.api.nvim_buf_get_lines(bufnr, row - 1, row, false)[1] or ""
  local alias, member = bufline:sub(1, col + 1):match("([%w_]+)%.([%w_]+)%s*%(")
  if not alias then
    -- OJO: `a, b = f() or g()` pierde el 2o valor (or ajusta a uno);
    -- la alternativa va en sentencia separada.
    alias, member = bufline:match("([%w_]+)%.([%w_]+)")
  end
  local here = vim.api.nvim_buf_get_name(bufnr)
  local title, hits
  if alias and member then
    local imp
    for _, l in ipairs(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)) do
      local p, a = l:match("^%s*%.?import%s+[\"']([^\"']+)[\"']%s+[aA][sS]%s+([%w_]+)")
      if a == alias then imp = p break end
    end
    if imp and imp:match("%.js$") then
      local base = vim.fn.fnamemodify(here, ":p:h")
      local file = vim.fn.fnamemodify(base .. "/" .. imp, ":p")
      title = alias .. "." .. member
      hits = buscar_def_en_archivo(file, member)
    end
  end
  if not hits or #hits == 0 then
    -- Sin import: objeto/funcion/id local (p. ej. `Shape.Cylinder` con
    -- `const Shape = {...}` en el mismo fichero) o palabra suelta.
    local name = member or vim.fn.expand("<cword>")
    if name == nil or name == "" then return false end
    -- Sin identificador (llave, operador, numero) no hay a donde saltar:
    -- antes abria un quickfix basura con la puntuacion.
    if not name:match("^[%w_]+$") then return false end
    title = name
    hits = buscar_def_en_archivo(here, name)
  end
  if not hits or #hits == 0 then return false end
  if #hits == 1 then
    local h = hits[1]
    if h.filename ~= here then
      vim.cmd("edit " .. vim.fn.fnameescape(h.filename))
    end
    vim.api.nvim_win_set_cursor(0, { h.lnum, h.col - 1 })
    vim.cmd("normal! zz")
  else
    vim.fn.setqflist({}, " ", { title = title, items = hits })
    vim.cmd("copen")
  end
  return true
end

-- Referencias sin LSP (JS/QML sin servidor): grep del simbolo en el proyecto.
local function buscar_referencias(bufnr)
  local ft = vim.bo[bufnr].filetype
  if ft ~= "qml" and not ft:match("^javascript") then return false end
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  local bufline = vim.api.nvim_buf_get_lines(bufnr, row - 1, row, false)[1] or ""
  local alias, member = bufline:sub(1, col + 1):match("([%w_]+)%.([%w_]+)%s*%(")
  if not alias then
    alias, member = bufline:match("([%w_]+)%.([%w_]+)")
  end
  local name = member or vim.fn.expand("<cword>")
  if name == nil or name == "" or not name:match("^[%w_]+$") then return false end
  if vim.fn.executable("rg") == 0 then return false end
  local out = vim.fn.systemlist({ "rg", "--vimgrep", "--smart-case", "-w", name, raiz_proyecto() })
  if vim.v.shell_error ~= 0 or #out == 0 then return false end
  local items = {}
  for _, l in ipairs(out) do
    local f, ln, co, txt = l:match("^(.-):(%d+):(%d+):(.*)$")
    if f then items[#items + 1] = { filename = f, lnum = tonumber(ln), col = tonumber(co), text = txt } end
  end
  if #items == 0 then return false end
  vim.fn.setqflist({}, " ", { title = "Referencias " .. name, items = items })
  vim.cmd("copen")
  return true
end

local function goto_definition()
  local bufnr = vim.api.nvim_get_current_buf()
  local enc = "utf-8"
  for _, c in ipairs(vim.lsp.get_clients({ bufnr = bufnr, method = "textDocument/definition" })) do
    enc = c.offset_encoding
    break
  end
  local params = vim.lsp.util.make_position_params(0, enc)
  local found = {}
  local resp = vim.lsp.buf_request_sync(bufnr, "textDocument/definition", params, 2000)
  if resp then
    for _, r in pairs(resp) do
      local res = r.result
      if type(res) == "table" then
        if res.uri ~= nil or res.targetUri ~= nil then
          found[#found + 1] = res
        elseif #res > 0 then
          vim.list_extend(found, res)
        end
      end
    end
  end
  if #found == 1 then
    vim.lsp.util.show_document(found[1], enc)
    return
  elseif #found > 1 then
    vim.fn.setqflist({}, " ", {
      title = "Definiciones LSP",
      items = vim.lsp.util.locations_to_items(found, enc),
    })
    vim.cmd("copen")
    return
  end
  if not buscar_clave_proyecto() then
    if not buscar_js_importado(bufnr) then
      vim.notify("Sin definición", vim.log.levels.INFO)
    end
  end
end

-------------------------------
-- LSP keymaps de desarrollo (buffer-local)
-------------------------------
-- Se agregan via LspAttach para que solo existan en buffers con LSP.
vim.api.nvim_create_autocmd("LspAttach", {
  group = vim.api.nvim_create_augroup("UserLSPMappings", { clear = true }),
  callback = function(args)
    local buf = args.buf
    local function bmap(mode, lhs, rhs, desc)
      vim.keymap.set(mode, lhs, rhs, { buffer = buf, desc = "LSP " .. desc })
    end

    -- Navegacion: definicion, hover, referencias
    -- qmlls no implementa declaration/implementation/typeDefinition
    -- (QML no tiene ese concepto): sin guard, vim.lsp suelta WARN
    -- "method ... not supported" (p. ej. `gi` en kube-effect).
    local function guarded(method, fn, label, fallback)
      return function()
        -- supports_method esta deprecado: se filtra por metodo en get_clients.
        if #vim.lsp.get_clients({ bufnr = buf, method = method }) > 0 then
          fn()
          return
        end
        -- Sin proveedor: en QML/JS se intenta el fallback textual
        -- (definicion para gd/gi/gD, grep para gr); si tampoco hay, INFO.
        if not (fallback or buscar_js_importado)(buf) then
          vim.notify(label .. ": sin proveedor LSP en este buffer", vim.log.levels.INFO)
        end
      end
    end
    bmap("n", "gd", goto_definition, "Go to definition (LSP + i18n)")
    bmap("n", "gD", guarded("textDocument/declaration", vim.lsp.buf.declaration, "declaration"), "Go to declaration")
    bmap("n", "K", vim.lsp.buf.hover, "Hover documentation")
    bmap("n", "gr", guarded("textDocument/references", vim.lsp.buf.references, "references", buscar_referencias), "References")
    bmap("n", "gi", guarded("textDocument/implementation", vim.lsp.buf.implementation, "implementation"), "Go to implementation")
    bmap("n", "<leader>D", guarded("textDocument/typeDefinition", vim.lsp.buf.type_definition, "Go to type definition"), "Go to type definition")

    -- Diagnosticos: navegar entre errores/warnings
    bmap("n", "[d", vim.diagnostic.goto_prev, "Previous diagnostic")
    bmap("n", "]d", vim.diagnostic.goto_next, "Next diagnostic")

    -- Acciones: code action y rename
    bmap({ "n", "v" }, "<leader>ca", vim.lsp.buf.code_action, "Code action")
    bmap("n", "<leader>rn", function()
      vim.ui.input({ prompt = "Rename to: ", default = vim.fn.expand "<cword>" }, function(new_name)
        if new_name then vim.lsp.buf.rename(new_name) end
      end)
    end, "Rename symbol")
  end,
})

-------------------------------
-- Docs del simbolo bajo el cursor (<leader>K): qmlls no documenta tipos
-- C++ (QtQuick ni el stub org.kde.kwin: hover vacio, sin definiciones).
-- KWinComponents.X -> api.kde.org; Math.X -> MDN; Component/onX ->
-- qml-component; resto Qt -> buscador de doc.qt.io.
-------------------------------
local function abrir_docs_simbolo()
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  local bufline = vim.api.nvim_get_current_line()
  local kwin = bufline:match("KWinComponents%.([%w_]+)")
  local alias, member = bufline:sub(1, col + 1):match("([%w_]+)%.([%w_]+)%s*%(")
  if not alias then
    alias, member = bufline:match("([%w_]+)%.([%w_]+)")
  end
  local name = member or vim.fn.expand("<cword>")
  local url
  if kwin then
    url = "https://api.kde.org/qml-org-kde-kwin-" .. kwin:lower() .. ".html"
  elseif alias == "Math" and member then
    url = "https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Math/" .. member
  elseif name == "Component" or (name and name:match("^on[A-Z]")) then
    url = "https://doc.qt.io/qt-6/qml-component.html"
  elseif name and name ~= "" and name:match("^[%w_]+$") then
    url = "https://doc.qt.io/qt-6/search-results.html?q=" .. name
  end
  if not url then
    vim.notify("Sin simbolo documentable bajo el cursor", vim.log.levels.INFO)
    return
  end
  vim.fn.jobstart({ "xdg-open", url }, { detach = true })
  vim.notify(url, vim.log.levels.INFO)
end
map("n", "<leader>K", abrir_docs_simbolo, { desc = "Docs online del simbolo (KDE/Qt/MDN)" })

-------------------------------
-- i18n: ir a la clave de traducción bajo el cursor
-------------------------------
-- En plantillas Angular las claves ('menu.emergency' | t) son strings
-- literales: ningún LSP (ni angularls) las resuelve al diccionario.
-- <leader>ti busca la clave en src/i18n/diccionario.ts del proyecto
-- (sube directorios, soporta monorepo) con Telescope o vimgrep.
map("n", "<leader>ti", function()
  if not buscar_clave_proyecto() then
    vim.notify("Sin clave bajo el cursor", vim.log.levels.WARN)
  end
end, { desc = "Buscar texto/clave en el proyecto" })

-------------------------------
-- Testing (neotest)
-------------------------------
local neotest_ok, neotest = pcall(require, "neotest")
if neotest_ok then
  map("n", "<leader>tt", function() neotest.run.run() end, { desc = "Test: run nearest" })
  map("n", "<leader>tf", function() neotest.run.run(vim.fn.expand "%") end, { desc = "Test: run file" })
  map("n", "<leader>ts", function() neotest.summary.toggle() end, { desc = "Test: toggle summary" })
  map("n", "<leader>to", function() neotest.output_panel.toggle() end, { desc = "Test: toggle output" })
  map("n", "<leader>td", function() neotest.run.run { strategy = "dap" } end, { desc = "Test: debug nearest" })
end

-------------------------------
-- Window splits
-------------------------------
map("n", "<leader>ws", "<cmd>split<cr>", { desc = "Split window horizontal" })
map("n", "<leader>wv", "<cmd>vsplit<cr>", { desc = "Split window vertical" })

------------------------------
-- Tab / S-Tab: placeholders de LuaSnip
------------------------------
-- Neovim 0.12 mapea <Tab>/<S-Tab> a vim.snippet (motor nativo), que no conoce
-- los snippets de LuaSnip. Este mapping los reemplaza para saltar placeholders
-- reales de LuaSnip y, si no hay snippet, cae al comportamiento normal (cmp lo
-- toma como fallback cuando instala sus propios mappings).
-- Solo salta placeholders de un snippet YA activo. No expande triggers:
-- eso se hace eligiendo el snippet en el menu de cmp y confirmando con <CR>.
-- (Antes usaba expand_or_jumpable(), que incluye expandable() y podia dejar
-- Tab sin hacer nada si habia un trigger bajo el cursor.)
local function snippet_jump(direction)
  local ok, ls = pcall(require, "luasnip")
  if ok then
    if direction == 1 and ls.jumpable(1) then
      ls.jump(1)
      return ""
    end
    if direction == -1 and ls.jumpable(-1) then
      ls.jump(-1)
      return ""
    end
  end
  return direction == 1 and "<Tab>" or "<S-Tab>"
end

map({ "i", "s" }, "<Tab>", function()
  return snippet_jump(1)
end, { expr = true, silent = true, desc = "Tab: LuaSnip placeholder / fallback" })

map({ "i", "s" }, "<S-Tab>", function()
  return snippet_jump(-1)
end, { expr = true, silent = true, desc = "S-Tab: LuaSnip placeholder back" })

------------------------------
-- Tema claro/oscuro automatico
------------------------------
-- Sigue el fondo real de la terminal (kitty). Fuerza el modo opuesto a mano.
map("n", "<leader>ut", function()
  require("configs.auto_theme").toggle()
end, { desc = "Toggle tema claro/oscuro (auto)" })

------------------------------
-- Botón secundario del mouse (click derecho)
------------------------------
-- Deshabilita el menú contextual de Neovim.
--   con selección (modo visual) -> copia al portapapeles
--   sin selección (modo normal) -> pega desde el portapapeles
map("n", "<RightMouse>", '"+p', { desc = "Click derecho: pegar" })
map("v", "<RightMouse>", '"+y', { desc = "Click derecho: copiar selección" })

------------------------------
-- Edición: guardar, yank, mover líneas
------------------------------
map({ "i", "v" }, "<C-s>", "<cmd>w<cr>", { desc = "Guardar archivo" })
map("n", "Y", "y$", { desc = "Yank hasta fin de línea" })

-- Mover líneas con Alt+j / Alt+k
map("n", "<A-j>", ":m .+1<cr>==", { desc = "Mover línea abajo" })
map("n", "<A-k>", ":m .-2<cr>==", { desc = "Mover línea arriba" })
map("v", "<A-j>", ":m '>+1<cr>gv=gv", { desc = "Mover selección abajo" })
map("v", "<A-k>", ":m '<-2<cr>gv=gv", { desc = "Mover selección arriba" })

-- NvChad usa <leader>rn para alternar relativenumber; el rename LSP es
-- buffer-local y gana en buffers con LSP. Movemos el toggle a <leader>rN.
map("n", "<leader>rN", "<cmd>set rnu!<cr>", { desc = "Toggle relative number" })

