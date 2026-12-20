local Net=require("tbnet")
local lfs=require("libs/libkoreader-lfs")
local sha256=require("ffi/sha2").sha256
local Update={version="0.2.0"}
local files={"_meta.lua","ca.pem","main.lua","tbinbox.lua","tbnet.lua","tbupdate.lua"}
local fail=Net.fail

local function parts(v)
    local a,b,c=tostring(v):match("^(%d+)%.(%d+)%.(%d+)$")
    if not a or #v>24 then fail("Неверная версия в обновлении.") end
    return {tonumber(a),tonumber(b),tonumber(c)}
end
function Update.check()
    local bundle=Net.update()
    if bundle.plugin~="telegrambooks" or bundle.format~=1 then fail("Неизвестный пакет обновления.") end
    local a,b=parts(bundle.version),parts(Update.version)
    for i=1,3 do
        if a[i]~=b[i] then
            if a[i]<b[i] then return nil end
            if type(bundle.notes)~="string" or #bundle.notes>800 then fail("Проверь описание версии.") end
            return bundle
        end
    end
end
local function removeKnown(dir)
    if lfs.symlinkattributes(dir,"mode")~="directory" then return end
    for _,name in ipairs(files) do os.remove(dir.."/"..name) end
    lfs.rmdir(dir)
end
local function prepare(dir,bundle)
    for _,name in ipairs(files) do
        local entry=bundle.files[name]
        if not entry or type(entry.data)~="string" or sha256(entry.data)~=entry.sha256 then
            fail("Ошибка проверки SHA-256 для "..name)
        end
        if name:match("%.lua$") and not loadstring(entry.data,"@"..name,"t") then
            fail("Код несовместим с этой версией KOReader.")
        end
        local path=dir.."/"..name
        local f=io.open(path,"wb")
        if not f then fail("Не удалось создать "..name) end
        local ok=f:write(entry.data)
        if not f:close() or not ok then fail("Не хватает места для обновления.") end
        local r=assert(io.open(path,"rb"))
        local data=r:read("*a")
        r:close()
        if data~=entry.data then fail("Ошибка записи "..name) end
    end
end
function Update.install(root,bundle)
    if Update.pending or not root:match("telegrambooks%.koplugin$") then fail("Проверь имя папки плагина и перезапусти KOReader.") end
    local tmp,backup=root..".new",root..".previous"
    removeKnown(tmp)
    if not lfs.mkdir(tmp) then fail("Не удалось создать временную папку.") end
    local ok,e=pcall(prepare,tmp,bundle)
    if not ok then removeKnown(tmp); error(e,0) end
    removeKnown(backup)
    if lfs.attributes(backup) or not os.rename(root,backup) then
        removeKnown(tmp)
        fail("Не удалось сохранить предыдущую версию. Установка отменена.")
    end
    if not os.rename(tmp,root) then
        if not os.rename(backup,root) then fail("Восстанови папку "..backup..", убрав .previous.") end
        removeKnown(tmp)
        fail("Установка отменена. Старая версия восстановлена.")
    end
    Update.pending=true
end
return Update
