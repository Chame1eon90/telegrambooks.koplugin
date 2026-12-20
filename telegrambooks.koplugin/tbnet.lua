-- Only fixed HTTPS origins. Never include a URL, token or server response in an error.
local http = require("socket.http")
local https = require("ssl.https")
local ltn12 = require("ltn12")
local timeouts = require("socketutil")
local JSON = require("json")
local Net = {}
local plugin_dir = debug.getinfo(1,"S").source:match("^@(.*/)")
-- LuaSec in older readers defaults to verify=none. Require a trusted chain and
-- a matching DNS SAN before LuaSocket is allowed to send the request line.
local function connector(host)
    if http.PROXY or not plugin_dir then Net.fail("Нужен прямой HTTPS-доступ без HTTP-прокси.") end
    local create = https.tcp({verify="peer", cafile=plugin_dir.."ca.pem",
        options={"all","no_sslv2","no_sslv3","no_tlsv1","no_tlsv1_1"}})
    return function()
        local conn = create()
        local connect = conn.connect
        conn.close=function(self) self.sock:close() end
        function conn:connect(name, port)
            if name~=host or tonumber(port)~=443 then return nil,"unexpected host" end
            local ok, err = connect(self,name,port)
            if not ok then return nil,err end
            local cert = self.sock:getpeercertificate()
            local san = cert and (cert:extensions() or {})["2.5.29.17"]
            for _,dns in ipairs(san and san.dNSName or {}) do
                dns=dns:lower()
                if dns==host or (dns:sub(1,2)=="*." and host:match("^[^.]+%.(.+)$")==dns:sub(3)) then
                    return 1
                end
            end
            return nil,"wrong certificate"
        end
        return conn
    end
end
function Net.fail(s) error({user=s}, 0) end
local fail = Net.fail
function Net.decode(s)
    local ok, obj = pcall(JSON.decode, s)
    if not ok or type(obj) ~= "table" then fail("Не удалось прочитать JSON. Данные не заменены.") end
    return obj
end
-- Limit actual bytes even without Content-Length. Stream books to a temporary file.
local function request(url, body, limit, file, expected)
    local chunks, total, start, problem = {}, 0, os.time()
    local headers = {["Accept-Encoding"]="identity"}
    local req = { url=url, redirect=false, headers=headers, method=body and "POST" or "GET" }
    local host=url:match("^https://([^/]+)/")
    local github=host=="raw.githubusercontent.com"
    if not github and host~="api.telegram.org" then fail("Неизвестный адрес.") end
    req.create = connector(host)
    if body then
        headers["Content-Type"] = "application/json"
        headers["Content-Length"] = tostring(#body)
        req.source = ltn12.source.string(body)
    end
    req.sink = function(chunk, err)
        if err then problem = "Обрыв соединения." end
        if chunk then
            total = total + #chunk
            if total > limit then problem = "Файл или ответ сервера слишком велик."
            elseif os.time()-start > (file and 120 or 40) then problem = "Превышено время ожидания."
            elseif file then
                if not file:write(chunk) then problem = "Ошибка записи. Проверь свободное место." end
            else chunks[#chunks+1] = chunk end
        end
        if problem then return nil, "aborted" end
        return 1
    end
    timeouts:set_timeout(file and 20 or 14, file and 120 or 40)
    local ok, success, code, h = pcall(http.request, req)
    timeouts:reset_timeout()
    code = tonumber(code)
    if problem then fail(problem) end
    if not ok or not success or not code then fail("Нет ответа. Проверь Wi-Fi, доступ к сети и дату на Kindle.") end
    if code ~= 200 then
        if github then fail("GitHub вернул HTTP "..code..". Проверь доступность репозитория и повтори позже.") end
        local msgs = {
            [401]="Проверь токен в @BotFather.",
            [403]="Доступ запрещён. Запусти бота и проверь, что он не заблокирован.",
            [409]="Другой сервис получает сообщения бота. Проверь webhook и другие устройства.",
            [429]="Слишком много запросов. Повтори через минуту.",
        }
        fail(msgs[code] or ("Сервис вернул HTTP "..code..". Проверь настройки и повтори позже."))
    end
    local len = h and tonumber(h["content-length"])
    if (expected and total ~= expected) or (len and total ~= len) or total == 0 then
        fail("Файл пришёл не полностью. Повтори загрузку.")
    end
    return table.concat(chunks)
end

function Net.api(token,method,args)
    local result=Net.decode(request("https://api.telegram.org/bot"..token.."/"..method,
        args and JSON.encode(args),4*1024*1024))
    if result.ok~=true or result.result==nil then fail("Ошибка Telegram при вызове "..method) end
    return result.result
end
function Net.download(token,doc,file)
    local meta=Net.api(token,"getFile",{file_id=doc.file_id})
    local p=meta.file_path
    if type(p)~="string" or not p:match("^[%w_./%-]+$") or p:find("..",1,true) then
        fail("Telegram не вернул путь к файлу.")
    end
    request("https://api.telegram.org/file/bot"..token.."/"..p,nil,20971520,file,meta.file_size or doc.size)
end
function Net.update()
    local url="https://raw.githubusercontent.com/Chame1eon90/telegrambooks.koplugin/main/update.json"
    return Net.decode(request(url,nil,1024*1024))
end
return Net
