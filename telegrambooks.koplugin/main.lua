local Widget=require("ui/widget/container/widgetcontainer")
local UI=require("ui/uimanager")
local Info=require("ui/widget/infomessage")
local Confirm=require("ui/widget/confirmbox")
local Network=require("ui/network/manager")
local Inbox=require("tbinbox")
local Update=require("tbupdate")
local Plugin=Widget:extend{name="telegrambooks",is_doc_only=false}
local function info(msg)
    UI:show(Info:new{text=msg})
end
local function confirm(text,label,action)
    UI:show(Confirm:new{text=text,ok_text=label,cancel_text="Отмена",ok_callback=action})
end
local function report(err)
    info(type(err)=="table" and err.user or "Ошибка Telegram Books. Проверь настройки и подключение.")
end
local function online(label,fn)
    Network:runWhenConnected(function()
        local box=Info:new{text=label}
        UI:show(box)
        UI:scheduleIn(0.15,function()
            local ok,err=pcall(fn)
            UI:close(box)
            if not ok then report(err) end
        end)
    end)
end
function Plugin:init()
    self.ui.menu:registerToMainMenu(self)
end
function Plugin:bind()
    local ok,err=pcall(Inbox.token)
    if not ok then return report(err) end
    local f=io.open("/dev/urandom","rb")
    if not f then return info("Не удалось создать код привязки.") end
    local code=f:read(4):gsub(".",function(c) return string.format("%02x",c:byte()) end)
    f:close()
    confirm("Отправь этот код отдельным сообщением в личный чат своего бота\n\n"..code..
        "\n\nЗатем нажми «Проверить». Бот должен использоваться только этим плагином.","Проверить",function()
        online("Проверяю код…",function()
            Inbox.bind(code)
            info("Чат привязан. Теперь перешли файл книги своему боту и нажми «Забрать книги».")
        end)
    end)
end
function Plugin:token()
    local dlg
    dlg=require("ui/widget/inputdialog"):new{
        title="Токен бота из @BotFather",input="",text_type="password",
        buttons={{
            {text="Отмена",id="close",callback=function() UI:close(dlg) end},
            {text="Сохранить",is_enter_default=true,callback=function()
                local t=dlg:getInputText()
                UI:close(dlg)
                online("Проверяю бота…",function() Inbox.set(t); self:bind() end)
            end},
        }},
    }
    UI:show(dlg)
    dlg:onShowKeyboard()
end
function Plugin:offer(path,prefix)
    if self.ui.file_chooser then self.ui.file_chooser:refreshPath() end
    confirm((prefix or "")..path,"Открыть",function()
        if self.ui.document then
            if self.ui.document.file~=path then self.ui:switchDocument(path) end
        else require("apps/reader/readerui"):showReader(path) end
    end)
end
function Plugin:sync()
    online("Получаю книги из Telegram…",function()
        local s,n,skip,more=Inbox.sync()
        local todo={}
        for _,b in ipairs(s.books) do if not b.path then todo[#todo+1]=b end end
        local done,path=0,nil
        for i=1,math.min(5,#todo) do
            local ok,r=pcall(Inbox.fetch,s,todo[i])
            if not ok then
                return info("Скачано: "..done..". Не удалось загрузить "..todo[i].name.."\n"..
                    (type(r)=="table" and r.user or "Ошибка загрузки.").."\nКниги доступны в списке.")
            end
            done=done+1
            path=r
        end
        local msg=done==0 and "Новых книг нет." or ("Скачано книг: "..done..".")
        if skip>0 then msg=msg.."\nПропущено: "..skip.." (формат или размер более 20 МБ)." end
        if more or #todo>done then msg=msg.."\nНажми «Забрать книги» ещё раз." end
        if done==1 then return self:offer(path,msg.."\n\n") end
        if done>0 then
            if self.ui.file_chooser then self.ui.file_chooser:refreshPath() end
            confirm(msg.."\n"..Inbox.folder(),"К списку",function() self:books() end)
        else info(msg) end
    end)
end
function Plugin:books()
    local ok,s=pcall(Inbox.load)
    if not ok then return report(s) end
    if #s.books==0 then return info("Пока пусто. Перешли книгу своему боту и нажми «Забрать книги».") end
    local menu
    local items={}
    for _,b in ipairs(s.books) do
        items[#items+1]={text=b.name,mandatory=Inbox.present(b) and "Открыть" or "Скачать",callback=function()
            UI:close(menu)
            if Inbox.present(b) then self:offer(b.path)
            else online("Скачиваю книгу…",function() self:offer(Inbox.fetch(s,b)) end) end
        end}
    end
    menu=require("ui/widget/menu"):new{title="Книги из Telegram",item_table=items,is_popout=false,is_borderless=true}
    UI:show(menu)
end
function Plugin:upgrade()
    if Update.pending then return info("Перезапусти KOReader для применения обновления.") end
    online("Проверяю обновления на GitHub…",function()
        local bundle=Update.check()
        if not bundle then return info("Установлена последняя версия Telegram Books "..Update.version) end
        confirm("Telegram Books "..Update.version.." → "..bundle.version.."\n\n"..bundle.notes..
            "\n\nПосле установки перезапусти KOReader.","Обновить",function()
            local ok,e=pcall(Update.install,self.path,bundle)
            if not ok then return report(e) end
            if require("device"):canRestart() then
                confirm("Установлена версия "..bundle.version..". Перезапустить KOReader?","Перезапустить",function()
                    self.ui.menu:exitOrRestart(function() UI:restartKOReader() end)
                end)
            else info("Установлена версия "..bundle.version..". Закрой и заново запусти KOReader.") end
        end)
    end)
end
function Plugin:addToMainMenu(items)
    items.telegrambooks={text="Telegram Books",sorting_hint="tools",sub_item_table={
        {text="Забрать книги",callback=function() self:sync() end},
        {text="Мои книги",callback=function() self:books() end,separator=true},
        {text="Привязать чат",callback=function() self:bind() end},
        {text="Ввести токен",callback=function() self:token() end},
        {text="Обновить с GitHub · "..Update.version,callback=function() self:upgrade() end},
        {text="Как пользоваться",callback=function()
            info("Введи токен бота и отправь боту код с экрана. Пересылай файлы книг в его личный чат. Забирай их в течение 24 часов. Лимит 20 МБ.\n\nПапка загрузок\n"..Inbox.folder())
        end},
        {text="Забыть бота",callback=function()
            confirm("Удалить токен, привязку и список? Скачанные файлы останутся.","Удалить",function()
                local ok,e=pcall(Inbox.clear)
                if ok then info("Привязка удалена.") else report(e) end
            end)
        end},
    }}
end
return Plugin
