local Net=require("tbnet")
local JSON=require("json")
local util=require("util")
local lfs=require("libs/libkoreader-lfs")
local settings=require("datastorage"):getSettingsDir().."/gkindle"
local fail=Net.fail
local Inbox={}
local extensions={epub=true,fb2=true,["fb2.zip"]=true,mobi=true,azw3=true,pdf=true,
    djvu=true,txt=true,rtf=true,cbz=true}
local function read(path)
    local f=io.open(path,"rb")
    if f then local s=f:read("*a"); f:close(); return s end
end
local function write(path,s)
    local f=io.open(path..".new","wb")
    if not f then fail("Не удалось создать файл настроек.") end
    local ok=f:write(s)
    if not f:close() or not ok or not os.rename(path..".new",path) then fail("Не удалось сохранить настройки.") end
end
function Inbox.token()
    local t=(read(settings..".token") or ""):gsub("^\239\187\191",""):gsub("^%s+",""):gsub("%s+$","")
    if not t:match("^%d+:[%w_%-]+$") or #t<25 or #t>150 then fail("Нужен токен своего бота. Открой «Ввести токен» или проверь settings/gkindle.token.") end
    return t
end
function Inbox.check(t)
    local me=Net.api(t,"getMe")
    if not me.username then fail("Telegram не вернул имя бота.") end
    local old=Inbox.load()
    if old.bot and old.bot~=t:match("^%d+") then fail("Сначала выбери «Забыть бота» для смены бота.") end
    if (Net.api(t,"getWebhookInfo").url or "")~="" then fail("У бота активен webhook. Плагин не меняет его настройки.") end
end
function Inbox.set(t)
    t=t:gsub("%s+","")
    if not t:match("^%d+:[%w_%-]+$") or #t<25 or #t>150 then fail("Проверь формат токена.") end
    Inbox.check(t)
    write(settings..".token",t)
end
function Inbox.load()
    local s=read(settings..".json")
    if s then return Net.decode(s) end
    return {books={}}
end
local function save(state) write(settings..".json",JSON.encode(state)) end
local function personal(m)
    return m and m.chat and m.chat.type=="private" and m.from and not m.from.is_bot and m.from.id==m.chat.id
end
local function updates(t,s)
    local args={limit=100,timeout=0,allowed_updates={"message"}}
    if s.offset and os.time()-(s.time or 0)<6*86400 then args.offset=s.offset end
    return Net.api(t,"getUpdates",args)
end
function Inbox.bind(code)
    local t=Inbox.token()
    Inbox.check(t)
    local s=Inbox.load()
    local list=updates(t,s)
    for _,u in ipairs(list) do
        local m=u.message
        if personal(m) and not m.forward_origin and m.text and m.text:lower():match("^%s*"..code.."%s*$") then
            if s.owner and s.owner~=m.chat.id then fail("Уже привязан другой чат. Сначала удали привязку.") end
            s.owner=m.chat.id
            s.bot=t:match("^%d+")
            save(s)
            return s
        end
    end
    fail("Код не найден. Отправь новый код в личный чат своего бота и повтори. Убедись, что другие программы не забирают сообщения.")
end
function Inbox.clear()
    os.remove(settings..".json")
    os.remove(settings..".token")
    if lfs.attributes(settings..".json") or lfs.attributes(settings..".token") then fail("Не удалось удалить настройки.") end
end
local function safe(name)
    name=name:gsub('[%c/\\:*?"<>|]',"_"):gsub("^%.*%s*",""):gsub("%s+$","")
    local ext=name:lower():match("%.(fb2%.zip)$") or name:lower():match("%.([%w]+)$")
    if not extensions[ext] then return end
    local base=name:sub(1,-#ext-2)
    if #base>170 then base=base:sub(1,170):gsub("[\192-\255][\128-\191]*$","") end
    return (base~="" and base or "Book").."."..ext
end
function Inbox.sync()
    local t,s=Inbox.token(),Inbox.load()
    if not s.owner or s.bot~=t:match("^%d+") then fail("Сначала выполни привязку чата.") end
    local list=updates(t,s)
    local skipped,new=0,0
    local seen={}
    for _,d in ipairs(s.books) do seen[d.uid]=d end
    for _,u in ipairs(list) do
        local m=u.message
        if personal(m) and m.chat.id==s.owner and m.document then
            local d=m.document
            local name=safe(d.file_name or "")
            if not name or (d.file_size or 0)>20971520 or not d.file_unique_id then
                skipped=skipped+1
            elseif not seen[d.file_unique_id] then
                local b={uid=d.file_unique_id,file_id=d.file_id,size=d.file_size,name=name}
                table.insert(s.books,1,b)
                seen[b.uid]=b
                new=new+1
            else
                seen[d.file_unique_id].file_id=d.file_id
            end
        end
        s.offset=u.update_id+1
        s.time=os.time()
    end
    -- Do not acknowledge an update until its file ID is safely on disk.
    save(s)
    return s,new,skipped,#list==100
end
function Inbox.folder()
    local home=G_reader_settings:readSetting("home_dir") or require("apps/filemanager/filemanagerutil").getDefaultDir()
    return home:gsub("/+$","").."/Telegram"
end
function Inbox.present(b)
    if not b.path then return false end
    local n=lfs.attributes(b.path,"size")
    return n and n>0 and (not b.size or n==b.size)
end
function Inbox.fetch(s,b)
    if Inbox.present(b) then return b.path end
    local folder=Inbox.folder()
    if not util.makePath(folder) then fail("Нет доступа к папке "..folder) end
    local name=safe(b.name)
    if not name then fail("Формат не поддерживается.") end
    local path=folder.."/"..name
    local i=1
    while lfs.attributes(path) do
        i=i+1
        path=folder.."/"..i.." - "..name
    end
    local tmp=folder.."/.gkindle-"..require("random").uuid()..".part"
    local t=Inbox.token()
    local f=io.open(tmp,"wb")
    if not f then fail("Нельзя записать файл.") end
    local ok,err=pcall(Net.download,t,b,f)
    local closed=f:close()
    if not ok or not closed or (b.size and lfs.attributes(tmp,"size")~=b.size) or not os.rename(tmp,path) then
        os.remove(tmp)
        if not ok then error(err,0) end
        fail("Ошибка записи книги. Проверь свободное место.")
    end
    b.path=path
    save(s)
    return path
end
return Inbox
