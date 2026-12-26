import SwiftUI
import AppKit
import Darwin

// Dotster edition: independent local data, no network services or process launchers.
struct DotsterTask: Codable, Identifiable, Equatable {
    let id: String
    var title: String
    var status: String
    var progress: Int?
    var detail: String
    var tool: String
    var project: String?
    var resume: String?
    var etaSeconds: Int?
    let created: Date
    var updated: Date
    var done: Bool { status == "complete" || status == "cancelled" }
    var running: Bool { status == "running" }
    var label: String {
        switch status {
        case "running": return "В работе"
        case "queued": return "В очереди"
        case "review": return "На проверке"
        case "waiting": return "Жду ответа"
        case "blocked": return "Заблокировано"
        case "deferred": return "Отложено"
        case "failed": return "Ошибка"
        case "complete": return "Готово"
        case "cancelled": return "Отменено"
        default: return "Статус неизвестен"
        }
    }
}
struct DotsterProject: Codable, Identifiable, Equatable {
    let id: String; var title: String; var detail: String; var updated: Date
}
struct DotsterState: Codable, Equatable {
    var schema = 1
    var tasks: [String:DotsterTask] = [:]
    var projects: [String:DotsterProject] = [:]

    var orderedTasks: [DotsterTask] {
        tasks.values.sorted { first, second in
            if first.updated != second.updated { return first.updated > second.updated }
            return first.id < second.id
        }
    }

    var overview: ProjectOverview {
        let active = orderedTasks.filter { !$0.done && $0.status != "deferred" }
        let grouped = Dictionary(grouping: active) { task -> String? in
            guard let id = task.project, projects[id] != nil else { return nil }
            return id
        }
        var groups = projects.values.map { project in
            ProjectGroup(id: project.id, title: project.title, tasks: grouped[project.id] ?? [])
        }
        groups.sort { first, second in
            if first.tasks.isEmpty != second.tasks.isEmpty { return !first.tasks.isEmpty }
            let order = first.title.localizedStandardCompare(second.title)
            if order != .orderedSame { return order == .orderedAscending }
            return (first.id ?? "") < (second.id ?? "")
        }
        if let unassigned = grouped[nil] {
            groups.append(ProjectGroup(id: nil, title: "Без проекта", tasks: unassigned))
        }
        return ProjectOverview(groups: groups, active: active)
    }
}

struct ProjectGroup: Identifiable {
    let id: String?
    let title: String
    let tasks: [DotsterTask]
}

struct ProjectOverview {
    let groups: [ProjectGroup]
    let active: [DotsterTask]

    func visible(_ filter: ProjectFilter) -> [ProjectGroup] {
        switch filter {
        case .all: return groups
        case .project(let id): return groups.filter { $0.id == id }
        }
    }
}

enum ProjectFilter: Hashable {
    case all
    case project(String?)
}

struct TaskCounts: Equatable {
    var running = 0
    var waiting = 0
    var blocked = 0
    var review = 0

    init(_ tasks: [DotsterTask]) {
        for task in tasks {
            switch task.status {
            case "running": running += 1
            case "waiting": waiting += 1
            case "blocked": blocked += 1
            case "review": review += 1
            default: break
            }
        }
    }
}
struct DotsterError: Error, LocalizedError {
    let text: String
    var errorDescription: String? { text }
}
final class DotsterStore {
    let directory: URL
    private var stateURL: URL { directory.appendingPathComponent("state.json") }
    private var lockURL: URL { directory.appendingPathComponent("state.lock") }
    init(directory: URL? = nil) throws {
        if let directory { self.directory = directory }
        else {
            guard let support=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first else {
                throw DotsterError(text:"Не найдена папка Application Support")
            }
            self.directory=support.appendingPathComponent("Dotster",isDirectory:true)
        }
        try FileManager.default.createDirectory(at:self.directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        var info=stat()
        guard lstat(self.directory.path,&info)==0, (info.st_mode & S_IFMT)==S_IFDIR, info.st_uid==getuid(),
              (info.st_mode & 0o077)==0 else {
            throw DotsterError(text:"Небезопасные права папки данных; ожидается личная папка владельца с режимом 700")
        }
        try withLock {
            var current=stat()
            if lstat(stateURL.path,&current)==0 { _=try readUnlocked() }
            else if errno==ENOENT{try writeUnlocked(DotsterState())}
            else{throw DotsterError(text:"Не удалось проверить локальное состояние")}
        }
    }
    private func withLock<T>(_ body:() throws -> T) throws -> T {
        let fd=open(lockURL.path,O_CREAT|O_RDWR|O_NOFOLLOW,mode_t(0o600))
        guard fd>=0 else { throw DotsterError(text:"Не удалось открыть локальную блокировку") }
        defer { close(fd) }
        var info=stat()
        guard fstat(fd,&info)==0,(info.st_mode&S_IFMT)==S_IFREG,info.st_uid==getuid(),(info.st_mode&0o077)==0,
              flock(fd,LOCK_EX)==0 else { throw DotsterError(text:"Небезопасная блокировка данных") }
        defer { flock(fd,LOCK_UN) }
        return try body()
    }
    private func readUnlocked() throws -> DotsterState {
        var info=stat()
        guard lstat(stateURL.path,&info)==0,(info.st_mode&S_IFMT)==S_IFREG,info.st_uid==getuid(),(info.st_mode&0o077)==0,
              info.st_size<=20_000_000 else { throw DotsterError(text:"Небезопасный или слишком большой файл состояния") }
        return try JSONDecoder().decode(DotsterState.self,from:Data(contentsOf:stateURL))
    }
    private func writeUnlocked(_ state:DotsterState) throws {
        let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
        let bytes=try encoder.encode(state)
        guard bytes.count<=20_000_000 else { throw DotsterError(text:"Достигнут предел локальной базы") }
        try bytes.write(to:stateURL,options:.atomic)
        guard chmod(stateURL.path,0o600)==0 else { throw DotsterError(text:"Не удалось защитить файл состояния") }
    }
    func read() throws -> DotsterState { try withLock { try readUnlocked() } }
    func change(_ update:(inout DotsterState)throws->Void) throws {
        try withLock { var state=try readUnlocked();try update(&state);try writeUnlocked(state) }
    }
}
let acceptedStatuses:Set<String>=["running","queued","review","waiting","blocked","deferred","failed","complete","cancelled","unknown"]
func validIdentifier(_ text: String) -> Bool {
    guard (1...80).contains(text.utf8.count) else { return false }
    return text.utf8.allSatisfy { byte in
        (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte)
            || byte == 46 || byte == 95 || byte == 45
    }
}
func checked(_ text:String,limit:Int) throws -> String {
    guard !text.isEmpty,text.count<=limit else { throw DotsterError(text:"Пустое или слишком длинное значение") }
    return text
}
func parseOptions(_ words:ArraySlice<String>,allowed:Set<String>)throws->[String:String]{
    let words=Array(words);var result:[String:String]=[:];var i=0
    while i<words.count {
        let key=words[i]
        guard allowed.contains(key),result[key]==nil,i+1<words.count else { throw DotsterError(text:"Неизвестный или неполный параметр: "+key) }
        result[key]=words[i+1];i+=2
    }
    return result
}
let cliHelp="""
Dotster — локальный CLI (вызов: исполняемый файл --cli ...)
  bootstrap
  show
  task ID "Название" STATUS [--progress 0..100] [--detail "Этап"] [--tool "Приложение"] [--project ID] [--resume-prompt "Продолжение"] [--eta-seconds N]
  project ID "Название" [--detail "Описание"]
  sync < updates.json
  self-test
STATUS: running, queued, review, waiting, blocked, deferred, failed, complete, cancelled, unknown
Процент без --progress сохраняется. Для явного сброса: --progress unknown.
"""
@discardableResult
func runDotsterCLI(_ args:[String],store:DotsterStore) throws -> String {
    guard let command=args.first else {return cliHelp}
    switch command {
    case "bootstrap": guard args.count==1 else{throw DotsterError(text:cliHelp)};return "Локальная база готова."
    case "show":
        guard args.count==1 else{throw DotsterError(text:cliHelp)}
        let e=JSONEncoder();e.outputFormatting=[.prettyPrinted,.sortedKeys];e.dateEncodingStrategy = .iso8601
        return String(decoding:try e.encode(store.read()),as:UTF8.self)
    case "sync":
        guard args.count == 1 else { throw DotsterError(text: cliHelp) }
        return try syncUpdates(readUpdates(), store: store)
    case "task":
        guard args.count >= 4, validTaskID(args[1]) else { throw DotsterError(text:cliHelp) }
        try store.change { state in try updateTask(args, state: &state) }
        return "Обновлено: "+args[1]+" · "+args[3]
    case "project":
        guard args.count>=3,validIdentifier(args[1]) else{throw DotsterError(text:cliHelp)}
        let title = try checked(args[2], limit: 200)
        let opt = try parseOptions(args.dropFirst(3), allowed: ["--detail"])
        try store.change { state in
            updateProject(id: args[1], title: title, detail: opt["--detail"], state: &state)
        }
        return "Проект обновлён: "+args[1]
    default:throw DotsterError(text:cliHelp)
    }
}

func validTaskID(_ id: String) -> Bool {
    let parts = id.components(separatedBy: ":")
    return parts.count <= 2 && parts.allSatisfy(validIdentifier)
}

func updateProject(id: String, title: String, detail: String?, state: inout DotsterState) {
    let text = detail ?? state.projects[id]?.detail ?? ""
    state.projects[id] = DotsterProject(id: id, title: title, detail: String(text.prefix(4000)), updated: Date())
}

func updateTask(_ args: [String], state: inout DotsterState) throws {
    guard acceptedStatuses.contains(args[3]) else { throw DotsterError(text: cliHelp) }
    let id=args[1],title=try checked(args[2],limit:200),status=args[3]
    let opt=try parseOptions(args.dropFirst(4),allowed:["--progress","--detail","--tool","--system","--project","--resume-prompt","--eta-seconds"])
    guard opt["--tool"]==nil || opt["--system"]==nil else{throw DotsterError(text:"Укажите --tool или --system, не оба")}
    var progress:Int?=nil;let hasProgress=opt["--progress"] != nil
    if let value=opt["--progress"],value != "unknown" {
        guard let n=Int(value),(0...100).contains(n) else{throw DotsterError(text:"Прогресс должен быть от 0 до 100 либо unknown")}
        guard status=="complete" || n<100 else{throw DotsterError(text:"100% допускается только при статусе complete")}
        progress=n
    }
    var eta:Int?=nil
    if let value=opt["--eta-seconds"] {
        guard let n=Int(value),(0...604800).contains(n) else{throw DotsterError(text:"Оценка времени: 0...604800 секунд")};eta=n==0 ? nil:n
    }
    if let project=opt["--project"], !validIdentifier(project){throw DotsterError(text:"Некорректный ID проекта")}
    if let project = opt["--project"], state.projects[project] == nil {
        throw DotsterError(text: "Сначала создайте проект")
    }
    if let separator = id.firstIndex(of: ":") {
        let namespace = String(id[..<separator])
        guard (opt["--project"] ?? state.tasks[id]?.project) == namespace else {
            throw DotsterError(text: "ID задачи должен соответствовать проекту")
        }
    }
    let now=Date()
    var t=state.tasks[id] ?? DotsterTask(id:id,title:title,status:status,progress:nil,detail:"",tool:"",project:nil,resume:nil,etaSeconds:nil,created:now,updated:now)
    let wasComplete=t.status=="complete"
    t.title=title;t.status=status;t.updated=now
    if status=="complete"{t.progress=100;t.etaSeconds=nil}
    else if hasProgress{t.progress=progress}
    else if wasComplete || t.progress==100{t.progress=nil}
    if let d=opt["--detail"] {t.detail=String(d.prefix(4000))}
    if let tool=opt["--tool"] ?? opt["--system"] {t.tool=String(tool.prefix(80))}
    if let project=opt["--project"] {t.project=project}
    if let resume=opt["--resume-prompt"] {t.resume=String(resume.prefix(4000))}
    if opt["--eta-seconds"] != nil && status != "complete" {t.etaSeconds=eta}
    state.tasks[id]=t
}

private let invalidUpdate = DotsterError(text: "Неверный формат пакета обновлений")

func readUpdates() throws -> Data {
    let limit = 1_000_000
    var data = Data()
    while let bytes = try FileHandle.standardInput.read(upToCount: 65536), !bytes.isEmpty {
        guard data.count + bytes.count <= limit else { throw invalidUpdate }
        data.append(bytes)
    }
    return data
}

private struct Updates: Decodable {
    struct Project: Decodable {
        let id: String
        let title: String
        let detail: String?
    }

    struct Task: Decodable {
        let project: String
        let id: String
        let title: String
        let status: String
        let progress: Int?
        let detail: String?
        let tool: String?
        let etaSeconds: Int?

        func arguments() throws -> [String] {
            guard validIdentifier(project), validIdentifier(id), acceptedStatuses.contains(status) else {
                throw invalidUpdate
            }
            var args = ["task", project + ":" + id, title, status, "--project", project]
            if let progress { args += ["--progress", String(progress)] }
            if let etaSeconds { args += ["--eta-seconds", String(etaSeconds)] }
            if let detail { args += ["--detail", detail] }
            if let tool { args += ["--tool", tool] }
            return args
        }
    }

    let projects: [Project]
    let tasks: [Task]

    static func decode(_ data: Data) throws -> Updates {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(root.keys) == ["projects", "tasks"],
              let projects = root["projects"] as? [[String: Any]],
              let tasks = root["tasks"] as? [[String: Any]],
              !projects.isEmpty || !tasks.isEmpty else { throw invalidUpdate }
        for project in projects {
            try validate(project, fields: ["id", "title", "detail"])
        }
        for task in tasks {
            try validate(task, fields: ["project", "id", "title", "status", "progress", "detail", "tool", "etaSeconds"])
        }
        guard let updates = try? JSONDecoder().decode(Updates.self, from: data) else { throw invalidUpdate }
        return updates
    }

    private static func validate(_ item: [String: Any], fields: Set<String>) throws {
        for (key, value) in item {
            guard fields.contains(key), !(value is NSNull) else { throw invalidUpdate }
            if let text = value as? String {
                let limit = key == "detail" ? 4000 : key == "title" ? 200 : 80
                guard text.count <= limit, !text.contains("\0"),
                      key != "title" || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw invalidUpdate
                }
            }
        }
    }
}

@discardableResult
func syncUpdates(_ data: Data, store: DotsterStore) throws -> String {
    let updates = try Updates.decode(data)
    var projects = Set<String>()
    var tasks = Set<String>()
    try store.change { state in
        for project in updates.projects {
            guard validIdentifier(project.id), projects.insert(project.id).inserted else { throw invalidUpdate }
            updateProject(id: project.id, title: project.title, detail: project.detail, state: &state)
        }
        for task in updates.tasks {
            let args = try task.arguments()
            guard tasks.insert(args[1]).inserted else { throw invalidUpdate }
            try updateTask(args, state: &state)
        }
    }
    return "Обновлено проектов: \(projects.count), задач: \(tasks.count)"
}

private let exampleUpdates = Data("""
{
    "projects": [
        {"id":"alpha","title":"Альфа"},
        {"id":"beta","title":"Бета"},
        {"id":"gamma","title":"Гамма"}
    ],
    "tasks": [
        {"project":"alpha","id":"build","title":"Сборка","status":"running","progress":45},
        {"project":"alpha","id":"test","title":"Проверка отчёта","status":"review"},
        {"project":"beta","id":"build","title":"Сборка","status":"waiting","detail":"Ожидается ответ"},
        {"project":"beta","id":"test","title":"Проверка данных","status":"blocked"},
        {"project":"gamma","id":"build","title":"Сборка","status":"complete"}
    ]
}
""".utf8)

private func testOverview(_ store: DotsterStore) throws {
    try syncUpdates(exampleUpdates, store: store)
    let initial = try store.read()
    let overview = initial.overview
    let counts = TaskCounts(overview.active)
    guard overview.groups.map({ $0.id }) == ["alpha", "beta", "gamma"],
          overview.visible(.all).count == 3,
          overview.visible(.project("beta")).first?.tasks.count == 2,
          overview.groups.last?.tasks.isEmpty == true,
          overview.active.count == 4,
          counts.running == 1, counts.review == 1, counts.waiting == 1, counts.blocked == 1,
          initial.tasks["gamma:build"]?.progress == 100,
          initial.tasks["alpha:build"]?.progress == 45 else {
        throw DotsterError(text: "Ошибка группировки или подсчёта задач")
    }
    for badTask in [
        #"{"project":"missing","id":"build","title":"Тест","status":"running"}"#,
        #"{"project":"alpha","id":"build","title":"Тест","status":"bad"}"#,
        #"{"project":"alpha","id":"beta:build","title":"Тест","status":"running"}"#,
        #"{"project":"alpha","id":"build","title":"Тест","status":"running","progress":100}"#,
        #"{"project":"alpha","id":"build","title":"Тест","status":"running","other":true}"#
    ] {
        let invalid = Data((#"{"projects":[{"id":"alpha","title":"Замена"}],"tasks":["# + badTask + "]}").utf8)
        guard (try? syncUpdates(invalid, store: store)) == nil, try store.read() == initial else {
            throw DotsterError(text: "Некорректный пакет изменил базу")
        }
    }
    let second = try DotsterStore(directory: store.directory)
    DispatchQueue.concurrentPerform(iterations: 2) { index in
        let project = index == 0 ? "alpha" : "beta"
        let data = Data("""
        {"projects":[],"tasks":[{"project":"\(project)","id":"build","title":"Сборка","status":"running","progress":\(index + 60)}]}
        """.utf8)
        _ = try? syncUpdates(data, store: index == 0 ? store : second)
    }
    try runDotsterCLI(["task","legacy","Без проекта","queued"], store: store)
    let updated = try store.read()
    guard updated.tasks["alpha:build"]?.progress == 60,
          updated.tasks["beta:build"]?.progress == 61,
          updated.tasks["gamma:build"] == initial.tasks["gamma:build"],
          updated.overview.visible(.project(nil)).first?.tasks.map({ $0.id }) == ["legacy"],
          updated.overview.groups.last?.id == nil else {
        throw DotsterError(text: "Ошибка параллельного обновления или изоляции задач")
    }
}

func dotsterSelfTest() throws -> String {
    let base=FileManager.default.temporaryDirectory.appendingPathComponent("dotster-test-"+UUID().uuidString,isDirectory:true)
    try FileManager.default.createDirectory(at:base,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    defer{try? FileManager.default.removeItem(at:base)}
    let a=try DotsterStore(directory:base.appendingPathComponent("A")),b=try DotsterStore(directory:base.appendingPathComponent("B"))
    guard try a.read()==DotsterState(),try b.read()==DotsterState() else{throw DotsterError(text:"Новая база не пустая")}
    _=try runDotsterCLI(["project","test","Тестовый проект","--detail","Изоляция"],store:a)
    _=try runDotsterCLI(["task","test","Тест","running","--progress","25","--project","test"],store:a)
    _=try runDotsterCLI(["task","test","Тест","running","--detail","Обновление"],store:a)
    guard try a.read().tasks["test"]?.progress==25,try b.read()==DotsterState() else{throw DotsterError(text:"Проверка изоляции или процента не прошла")}
    _=try runDotsterCLI(["task","test","Тест","review"],store:a)
    _=try runDotsterCLI(["task","test","Тест","complete"],store:a)
    guard try a.read().tasks["test"]?.progress==100 else{throw DotsterError(text:"Проверка завершения не прошла")}
    _=try runDotsterCLI(["task","test","Тест","running","--progress","unknown"],store:a)
    guard try a.read().tasks["test"]?.progress==nil,try b.read()==DotsterState() else{throw DotsterError(text:"Проверка сброса или изоляции не прошла")}
    try testOverview(b)
    for name in ["A","B"] { let dir=base.appendingPathComponent(name);var info=stat()
        guard lstat(dir.path,&info)==0,(info.st_mode&0o777)==0o700 else{throw DotsterError(text:"Права директории")}
        for f in ["state.json","state.lock"] {guard lstat(dir.appendingPathComponent(f).path,&info)==0,(info.st_mode&0o777)==0o600 else{throw DotsterError(text:"Права файла")}}
    }
    return "PASS: две пустые независимые базы; проект; создание, обновление и завершение задачи; сохранение/сброс прогресса; права 700/600; три проекта, счётчики, фильтр, изоляция ID, откат и параллельные обновления."
}

private let studioBackground=Color(red:0.11,green:0.12,blue:0.15)
private let studioSurface=Color(red:0.17,green:0.18,blue:0.22)
private let studioAccent=Color(red:0.65,green:0.49,blue:0.83)
private let studioWire=Color(red:0.43,green:0.78,blue:0.68)
private let studioReview=Color(red:0.48,green:0.86,blue:0.76)
private let studioBlocked = Color(red: 1, green: 0.48, blue: 0.46)
private let studioWait=Color(red:0.84,green:0.67,blue:0.42)
private let studioInk=Color(red:0.91,green:0.92,blue:0.96)
private let studioGrey=Color(red:0.65,green:0.67,blue:0.73)
struct DotsterHex:Shape {
    func path(in r:CGRect)->Path {
        let points=[CGPoint(x:0.49,y:0.03),CGPoint(x:0.91,y:0.24),CGPoint(x:0.96,y:0.67),CGPoint(x:0.52,y:0.96),CGPoint(x:0.08,y:0.75),CGPoint(x:0.06,y:0.32)].map{CGPoint(x:$0.x*r.width,y:$0.y*r.height)}
        func lerp(_ a:CGPoint,_ b:CGPoint,_ f:CGFloat)->CGPoint{CGPoint(x:a.x+(b.x-a.x)*f,y:a.y+(b.y-a.y)*f)}
        var p=Path();p.move(to:lerp(points[0],points[5],0.25))
        for i in 0..<points.count{let v=points[i],n=points[(i+1)%points.count],q=points[(i+points.count-1)%points.count]
            if i>0{p.addLine(to:lerp(v,q,0.25))};p.addQuadCurve(to:lerp(v,n,0.25),control:v)}
        p.closeSubpath();return p
    }
}
struct DotsterAvatar:View {
    let size:CGFloat
    var body:some View {
        DotsterHex().fill(studioAccent).overlay(
            HStack(spacing:size*0.12){Capsule().fill(studioBackground).frame(width:size*0.096,height:size*0.14);Capsule().fill(studioBackground).frame(width:size*0.096,height:size*0.14)}
        ).frame(width:size,height:size).accessibilityLabel("Dotster")
    }
}
struct StudioStars:View {
    var body:some View {
        Canvas{context,size in
            for i in 0..<120{
                let x=CGFloat((i*73+19)%997)/997*size.width,y=CGFloat((i*137+71)%991)/991*size.height
                let radius:CGFloat=i%11==0 ? 1:0.55
                context.fill(Path(ellipseIn:CGRect(x:x,y:y,width:radius*2,height:radius*2)),with:.color(.white.opacity(i%11==0 ? 0.19:0.065)))
            }
        }.accessibilityHidden(true).allowsHitTesting(false)
    }
}
@MainActor final class DotsterModel:ObservableObject {
    @Published var state=DotsterState()
    @Published var error:String?
    private var store:DotsterStore?
    private var watcher:DispatchSourceFileSystemObject?
    init(store:DotsterStore? = nil){self.store=store}
    func start(){
        guard watcher==nil else{return}
        do{if store==nil{store=try DotsterStore()};reload()
            guard let store else{return}
            let fd=open(store.directory.path,O_EVTONLY)
            guard fd>=0 else{error="Локальное наблюдение недоступно; обновите вручную";return}
            let source=DispatchSource.makeFileSystemObjectSource(fileDescriptor:fd,eventMask:[.write,.rename,.delete],queue:.main)
            source.setEventHandler{[weak self] in self?.reload()};source.setCancelHandler{close(fd)}
            watcher=source;source.resume()
        }catch{self.error=error.localizedDescription}
    }
    func reload(){do{if let store{state=try store.read();error=nil}}catch{self.error=error.localizedDescription}}
    deinit{watcher?.cancel()}
    var tasks: [DotsterTask] { state.orderedTasks }
    var overview: ProjectOverview { state.overview }
    var history:[DotsterTask]{tasks.filter{$0.done}}
    var projects: [DotsterProject] { state.projects.values.sorted { $0.updated > $1.updated } }
}
struct DotsterCard:View {
    let task:DotsterTask
    let action:()->Void
    private var edge: Color {
        switch task.status {
        case "review": return studioReview
        case "running": return studioWire
        case "failed", "blocked": return studioBlocked
        case "unknown": return studioGrey
        default: return studioWait
        }
    }
    var body:some View {
        Button(action:action){
            VStack(alignment:.leading,spacing:7){
                HStack{Text(task.label.uppercased()).font(.system(size:10,weight:.semibold)).tracking(0.7).foregroundStyle(edge)
                    Spacer(minLength:3)
                    if let p=task.progress{Text("\(p)%").font(.system(size:18,weight:.semibold,design:.rounded)).foregroundStyle(studioInk)}
                }
                Text(task.title).font(.system(size:15,weight:.semibold,design:.rounded)).foregroundStyle(studioInk).lineLimit(2)
                if !task.detail.isEmpty{Text(task.detail).font(.system(size:11)).foregroundStyle(studioGrey).lineLimit(2)}
                if let p=task.progress{GeometryReader{g in ZStack(alignment:.leading){Capsule().fill(.white.opacity(0.08));Capsule().fill(edge.opacity(0.8)).frame(width:g.size.width*CGFloat(p)/100)}}.frame(height:3)}
                if !task.tool.isEmpty || task.etaSeconds != nil {
                    HStack{Text(task.tool.isEmpty ? "":task.tool).lineLimit(1)
                        Spacer();if let seconds=task.etaSeconds,task.running{Text("≈ \(max(1,seconds/60)) мин")}}
                    .font(.system(size:10)).foregroundStyle(studioGrey)
                }
            }.padding(12)
             .frame(maxWidth:.infinity,alignment:.leading)
             .background(task.status=="review" ? Color.clear:studioSurface,in:RoundedRectangle(cornerRadius:13))
             .overlay(RoundedRectangle(cornerRadius:13).strokeBorder(edge.opacity(task.status=="review" ? 0.9:0.18),lineWidth:1))
        }.buttonStyle(.plain)
        .accessibilityLabel(task.title+", "+task.label)
    }
}
enum DotsterSheet:Identifiable {
    case history,projects,task(DotsterTask),deferred
    var id:String{switch self{case .history:return "history";case .projects:return "projects";case .deferred:return "deferred";case .task(let t):return "task:"+t.id}}
}
struct StatusSummary: View {
    let counts: TaskCounts

    var body: some View {
        HStack(spacing: 8) {
            label("В работе", counts.running, studioWire)
            label("Ждут", counts.waiting, studioWait)
            label("Блок", counts.blocked, studioBlocked)
            label("Проверка", counts.review, studioReview)
        }
        .font(.system(size: 11, weight: .medium))
        .monospacedDigit()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("В работе: \(counts.running), ждут ответа: \(counts.waiting), заблокировано: \(counts.blocked), на проверке: \(counts.review)")
    }

    private func label(_ title: String, _ value: Int, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(studioGrey)
            Text(String(value)).foregroundStyle(value == 0 ? studioGrey : color)
        }
    }
}

struct ProjectPanel: View {
    let group: ProjectGroup
    let select: (DotsterTask) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: group.id == nil ? "tray" : "folder.fill")
                    .foregroundStyle(studioAccent)
                Text(group.title)
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .lineLimit(2)
                    .help(group.title)
                Spacer(minLength: 0)
                Text("Задач: \(group.tasks.count)")
                    .font(.caption).foregroundStyle(studioGrey)
            }
            StatusSummary(counts: TaskCounts(group.tasks))
            if group.tasks.isEmpty {
                Text("Нет активных задач")
                    .font(.callout).foregroundStyle(studioGrey)
                    .frame(maxWidth: .infinity, minHeight: 58)
            }
            ForEach(group.tasks) { task in
                DotsterCard(task: task) { select(task) }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(studioSurface.opacity(0.46), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(studioAccent.opacity(0.25)))
    }
}

struct DotsterStage:View {
    @ObservedObject var model:DotsterModel
    @State private var filter = ProjectFilter.all
    @State private var mini=false
    @State private var previousSize=CGSize(width:900,height:600)
    @State private var sheet:DotsterSheet?
    private func toggleMini(){
        if !mini,let window=NSApp.keyWindow{previousSize=window.contentLayoutRect.size}
        mini.toggle()
        DispatchQueue.main.async{if let w=NSApp.keyWindow{w.setContentSize(mini ? NSSize(width:235,height:245):previousSize)}}
    }
    private func canvas(_ overview: ProjectOverview) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button(action: toggleMini) { DotsterAvatar(size: 48) }
                    .buttonStyle(.plain).help("Свернуть")
                VStack(alignment: .leading, spacing: 5) {
                    Text("Проектов: \(model.state.projects.count)   ·   Активных задач: \(overview.active.count)")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                    StatusSummary(counts: TaskCounts(overview.active))
                }
                Spacer()
                let selected = filter == .all ? "Все проекты" : overview.visible(filter).first?.title ?? "Все проекты"
                Menu {
                    Button("Все проекты") { filter = .all }
                    Divider()
                    ForEach(overview.groups) { group in
                        Button(group.title) { filter = .project(group.id) }
                    }
                } label: {
                    HStack {
                        Text(selected).lineLimit(1)
                        Spacer(minLength: 5)
                        Image(systemName: "chevron.down").font(.caption)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(studioSurface, in: RoundedRectangle(cornerRadius: 8))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 190)
                .help("Выбрать проект")
                .accessibilityLabel("Проект: " + selected)
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            if overview.groups.isEmpty {
                Text("Пока нет проектов и активных задач")
                    .foregroundStyle(studioGrey).frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 275), spacing: 12, alignment: .top)], spacing: 12) {
                        ForEach(overview.visible(filter)) { group in
                            ProjectPanel(group: group) { sheet = .task($0) }
                        }
                    }
                    .padding(.horizontal, 16).padding(.bottom, 12)
                }
            }
        }
        .background(StudioStars())
        .onChange(of: overview.groups.map { $0.id }) { _, ids in
            if case .project(let id) = filter, !ids.contains(id) { filter = .all }
        }
    }

    var body:some View {
        let overview = model.overview
        Group{
            if mini {
                VStack(spacing:8){
                    Button(action:toggleMini){DotsterAvatar(size:100)}.buttonStyle(.plain).help("Развернуть")
                    Text(overview.active.isEmpty ? "В ожидании":overview.active.count==1 ? "Одна задача":"Задач: \(overview.active.count)").font(.system(size:12,weight:.semibold))
                    ForEach(Array(overview.active.prefix(2))) { t in
                        Button { sheet = .task(t) } label: {
                            Text(t.title + (t.progress.map { " · \($0)%" } ?? ""))
                                .font(.system(size: 10)).lineLimit(1).foregroundStyle(studioGrey)
                        }.buttonStyle(.plain)
                    }
                }.frame(minWidth:220,minHeight:215).padding(8)
            }else{
                VStack(spacing:0){
                    HStack(spacing:12){
                        Image(systemName:"desktopcomputer").foregroundStyle(studioAccent)
                        Text("Dotster").font(.system(size:13,weight:.semibold,design:.rounded))
                        Text("Локально").font(.system(size:10)).foregroundStyle(studioGrey)
                        Spacer()
                        Button{sheet = .projects}label:{Image(systemName:"folder")}.help("Проекты")
                        Button{sheet = .deferred}label:{Image(systemName:"clock")}.help("Отложенные")
                        Button{sheet = .history}label:{Image(systemName:"clock.arrow.circlepath")}.help("История")
                        Button{model.reload()}label:{Image(systemName:"arrow.clockwise")}.help("Обновить")
                    }.buttonStyle(.plain).padding(14).background(studioSurface)
                    if let error=model.error{Text(error).font(.caption).foregroundStyle(.orange).padding(6)}
                    canvas(overview)
                    HStack{Text("ГОТОВО").font(.system(size:10,weight:.semibold)).tracking(1).foregroundStyle(studioGrey);Spacer();Button("История"){sheet = .history}.font(.system(size:11)).buttonStyle(.plain)}
                        .padding(.horizontal,16).padding(.top,10)
                    if !model.history.isEmpty {
                        ScrollView(.horizontal){HStack(spacing:8){ForEach(Array(model.history.prefix(5))){t in
                            Button{sheet = .task(t)}label:{HStack{Image(systemName:t.status=="complete" ? "checkmark.circle.fill":"xmark.circle").foregroundStyle(studioWire);Text(t.title).lineLimit(1);if t.status=="complete"{Text("100%").foregroundStyle(studioGrey)}}.font(.system(size:11)).padding(9).background(studioSurface,in:RoundedRectangle(cornerRadius:9))}.buttonStyle(.plain)
                        }}.padding(.horizontal,16)}.scrollIndicators(.hidden).padding(.vertical,8)
                    }else{Text("Пока нет завершённых задач").font(.system(size:11)).foregroundStyle(studioGrey).frame(maxWidth:.infinity,alignment:.leading).padding(16)}
                }.frame(minWidth:660,minHeight:420)
            }
        }.foregroundStyle(studioInk).background(studioBackground)
            .preferredColorScheme(.dark)
            .onAppear{model.start()}
            .sheet(item:$sheet){item in DotsterInspector(model:model,sheet:item)}
    }
}
struct DotsterInspector:View {
    @ObservedObject var model:DotsterModel;let sheet:DotsterSheet
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack{Text(heading).font(.title2.bold());Spacer();Button("Закрыть"){dismiss()}}
            Divider()
            ScrollView{
                switch sheet{
                case .history: list(model.history,empty:"История пока пуста")
                case .deferred:list(model.tasks.filter{$0.status=="deferred"},empty:"Нет отложенных задач")
                case .projects:
                    if model.projects.isEmpty{Text("Пока нет проектов").foregroundStyle(studioGrey)}
                    ForEach(model.projects){p in
                        VStack(alignment:.leading,spacing:8){
                            Text(p.title).font(.headline)
                            if !p.detail.isEmpty{Text(p.detail).foregroundStyle(studioGrey).textSelection(.enabled)}
                            ForEach(model.tasks.filter{$0.project==p.id}){t in Text(t.label+" · "+t.title).font(.caption)}
                        }.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(studioSurface,in:RoundedRectangle(cornerRadius:12))
                    }
                case .task(let t):detail(model.state.tasks[t.id] ?? t)
                }
            }
        }.padding(20).frame(minWidth:440,minHeight:330).foregroundStyle(studioInk).background(studioBackground)
    }
    private var heading:String{switch sheet{case .history:return "История";case .projects:return "Проекты";case .deferred:return "Отложенные задачи";case .task:return "Задача"}}
    @ViewBuilder private func list(_ rows:[DotsterTask],empty:String)->some View {
        if rows.isEmpty{Text(empty).foregroundStyle(studioGrey)}
        ForEach(rows){t in detail(t).padding(12).frame(maxWidth:.infinity,alignment:.leading).background(studioSurface,in:RoundedRectangle(cornerRadius:10))}
    }
    private func detail(_ t:DotsterTask)->some View{
        VStack(alignment:.leading,spacing:8){
            Text(t.project.flatMap { model.state.projects[$0]?.title } ?? "Без проекта")
                .font(.caption).foregroundStyle(studioAccent)
            Text(t.title).font(.headline).textSelection(.enabled)
            Text(t.label+(t.progress.map{" · \($0)%"} ?? " · процент неизвестен")).foregroundStyle(studioGrey)
            if !t.detail.isEmpty{Text(t.detail).textSelection(.enabled)}
            if !t.tool.isEmpty{Text("Инструмент, указанный исполнителем: "+t.tool).font(.caption).foregroundStyle(studioGrey)}
            if let resume=t.resume,!resume.isEmpty{Text("Продолжение").font(.caption.bold());Text(resume).textSelection(.enabled)}
            Text(t.updated.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(studioGrey)
        }
    }
}
struct DotsterApp:App {
    @StateObject private var model=DotsterModel()
    var body:some Scene {
        WindowGroup("Dotster"){DotsterStage(model:model)}
            .defaultSize(width:900,height:600)
            .windowResizability(.contentMinSize)
    }
}
@main struct DotsterEntry {
    @MainActor static func main(){
        umask(0o077)
        let args=Array(CommandLine.arguments.dropFirst())
        if args.first=="--cli"{
            do{
                let words=Array(args.dropFirst())
                if words.isEmpty || words==["help"] || words==["--help"]{print(cliHelp)}
                else if words==["self-test"]{print(try dotsterSelfTest())}
                else{print(try runDotsterCLI(words,store:DotsterStore()))}
            }catch{fputs("Ошибка: "+error.localizedDescription+"\n",stderr);exit(1)}
        }else{
            #if QA
            if args.first=="--qa-render",args.count==2{
                do{
                    let store = try DotsterStore(directory: FileManager.default.temporaryDirectory
                        .appendingPathComponent("dotster-qa-" + UUID().uuidString))
                    defer { try? FileManager.default.removeItem(at: store.directory) }
                    try syncUpdates(exampleUpdates, store: store)
                    let model = DotsterModel(store: store)
                    model.start()
                    let view = NSHostingView(rootView: DotsterStage(model: model))
                    view.appearance = NSAppearance(named: .darkAqua)
                    view.frame = CGRect(x: 0, y: 0, width: 900, height: 600)
                    view.layoutSubtreeIfNeeded()
                    guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                        throw DotsterError(text: "Render failed")
                    }
                    view.cacheDisplay(in: view.bounds, to: image)
                    guard let bytes = image.representation(using: .png, properties: [:]) else {
                        throw DotsterError(text: "Render failed")
                    }
                    try bytes.write(to: URL(fileURLWithPath: args[1]))
                    print("PASS: synthetic UI render")
                }catch{fputs(error.localizedDescription+"\n",stderr);exit(1)}
                return
            }
            #endif
            DotsterApp.main()
        }
    }
}
