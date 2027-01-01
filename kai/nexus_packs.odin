package kai

import "core:mem"
import "core:os"
import "core:slice"
import "core:strings"
import "core:time"
import "kai:std/base"
import "kai:store"

// The code of Nexus Lang in a workspace, shared with nxc, which edits and
// compiles it there (docs/NEXUS.md). .kai/nx holds the address of its root in
// hex and a line end. Its objects are those of a commit, under the same
// addresses, in two places that hold the same bytes:
//
// - nxc reads and writes packs of its own in .kai/packs/local: MPAK, each
//   written whole, named by its BLAKE3 and never changed.
// - Kai keeps its store for every workspace of the machine, which nxc does not read.
//
// A snapshot takes from the packs what the store lacks of the code .kai/nx
// names, and whatever changes the code of the working copy first leaves in the
// packs what nxc needs to read it, then writes .kai/nx. .kai/nx-base says the
// code Kai left there last, so what nxc wrote since is told from what a switch
// or another workspace changed in the view, and the two are merged. .kai/nx
// that is not there says nothing: it is written again, and code goes away by
// naming the folder of nothing.
//
// nxc locks the folder .kai while it reads or writes its packs; Kai takes that
// lock to write there, and only then.

@(private) NX_FILE :: STATE_FOLDER+"/nx"
@(private) NX_BASE_FILE :: STATE_FOLDER+"/nx-base"
@(private) NX_PACKS :: STATE_FOLDER+"/packs"
// Meta is where nxc writes and Kai does; data, where kai-cli of Nexus leaves the files it pulled.
@(private) NX_PACK_FOLDERS :: [Nx_Pack_Kind]string{.Meta=NX_PACKS+"/local/meta",.Data=NX_PACKS+"/local/data"}
// What nxc keeps in STATE_FOLDER besides its packs, all of it made again from them.
@(private) NX_FILES :: [?]string{"nx","nx-base","nx-catalog","nx-checked","nx-tests"}

@(private) MPAK_MAGIC :: u32('M')|u32('P')<<8|u32('A')<<16|u32('K')<<24
@(private) MPAK_MAX :: 64<<20
@(private) MPAK_TARGET :: 48<<20
@(private) MPAK_SUFFIX :: ".mpak"

@(private)
Nx_Pack_Kind :: enum u8 {Meta,Data}

@(private)
Mpak_Head :: struct #packed {
    magic:u32,
    version:u16,
    kind:Nx_Pack_Kind,
    reserved:u8,
} // + for each chunk, by address: its address, bytes u32 and bytes; then [count]Mpak_Entry and a Mpak_Footer

@(private)
Mpak_Entry :: struct #packed {
    address:store.Hash,
    offset:u64, // of its bytes
    size:u32,
}

@(private)
Mpak_Footer :: struct #packed {
    using head:Mpak_Head,
    count:u32,
    index:u64,
    index_size:u64,
    index_sum:store.Hash,
    sum:store.Hash, // of all before it: the name of the pack
}

#assert(size_of(Mpak_Head)==8 && size_of(Mpak_Entry)==44 && size_of(Mpak_Footer)==92)
@(private) MPAK_RECORD :: size_of(store.Hash)+size_of(u32)

@(private)
Mpak_Place :: struct {pack:int,offset:u64,size:u32}

// The packs of a workspace, open, and where each chunk is. An open pack reads
// on though nxc, which joins small ones, removes it meanwhile.
@(private)
Nx_Packs :: struct {
    files:[dynamic]^os.File,
    paths:[dynamic]string,
    index:map[store.Hash]Mpak_Place,
}

@(private)
nx_packs_open :: proc(root:string) -> (p:Nx_Packs) {
    p.files=make([dynamic]^os.File,context.temp_allocator)
    p.paths=make([dynamic]string,context.temp_allocator)
    p.index=make(map[store.Hash]Mpak_Place,context.temp_allocator)
    folders:=NX_PACK_FOLDERS
    for folder,kind in folders {
        at:=path_join(root,folder)
        listed,_:=base.folder_list(at,context.temp_allocator)
        for entry in listed {nx_pack_add(&p,path_join(at,entry.name),entry.name,kind)}
    }
    return
}

@(private)
nx_packs_close :: proc(p:^Nx_Packs) {
    for file in p.files {os.close(file)}
    p^={}
}

// Adds the pack at path. One that does not read, or that went since it was
// listed, adds nothing: what only it held is missing.
@(private)
nx_pack_add :: proc(p:^Nx_Packs,path,name:string,kind:Nx_Pack_Kind) -> bool {
    if len(name)!=64+len(MPAK_SUFFIX) || !strings.has_suffix(name,MPAK_SUFFIX) {return false}
    sum:=store.parse_hex(name[:64]) or_return
    file,oe:=os.open(path)
    if oe!=nil {return false}
    kept:=false
    defer if !kept {os.close(file)}
    size,se:=os.file_size(file)
    if se!=nil || size<size_of(Mpak_Head)+size_of(Mpak_Footer) || size>MPAK_MAX {return false}
    f:Mpak_Footer
    file_read_at(file,mem.ptr_to_bytes(&f),size-size_of(f)) or_return
    if f.magic!=MPAK_MAGIC || f.version!=1 || f.kind!=kind || f.reserved!=0 || f.sum!=sum || f.count==0 {return false}
    if f.index_size!=u64(f.count)*size_of(Mpak_Entry) || f.index+f.index_size!=u64(size)-size_of(f) {return false}
    entries,me:=make([]Mpak_Entry,f.count,context.temp_allocator)
    if me!=nil {return false}
    file_read_at(file,slice.to_bytes(entries),i64(f.index)) or_return
    if store.address_of_bytes(slice.to_bytes(entries))!=f.index_sum {return false}
    next:=u64(size_of(Mpak_Head))
    for e in entries {
        if e.offset!=next+MPAK_RECORD || e.size==0 || e.size>store.CHUNK_MAX {return false}
        next=e.offset+u64(e.size)
    }
    if next!=f.index {return false}
    for e in entries {
        if e.address not_in p.index {p.index[e.address]={len(p.files),e.offset,e.size}}
    }
    append(&p.files,file)
    append(&p.paths,strings.clone(path,context.temp_allocator))
    kept=true
    return true
}

@(private)
file_read_at :: proc(file:^os.File,buffer:[]u8,offset:i64) -> bool {
    for at:=0;at<len(buffer); {
        n,e:=os.read_at(file,buffer[at:],offset+i64(at))
        if n<=0 {return false}
        at+=n
        if e!=nil && at<len(buffer) {return false}
    }
    return true
}

// The bytes of a chunk the packs hold, in buffer, which takes CHUNK_MAX: they are those of its address.
@(private)
nx_pack_read :: proc(p:^Nx_Packs,address:store.Hash,buffer:[]u8) -> (bytes:[]u8,ok:bool) {
    at:=p.index[address] or_return
    bytes=buffer[:at.size]
    file_read_at(p.files[at.pack],bytes,i64(at.offset)) or_return
    return bytes,store.address_of_bytes(bytes)==address
}

// Visits the objects of a code whose folder is in the store: its modules, but
// those of known, and what they hold. bring is called for each object before
// what it names is read.
@(private)
nx_objects :: proc(s:^store.Store,root,known:store.Hash,data:rawptr,bring:proc(data:rawptr,address:store.Hash) -> Error) -> Error {
    bring(data,root) or_return
    was:=make(map[store.Hash]struct{},context.temp_allocator)
    entries:=make([dynamic]Tree_Entry,context.temp_allocator)
    if known!={} {
        if _,e:=folder_get(s,known,&entries,nil,context.temp_allocator);e==.None {
            for x in entries {was[x.address]={}}
        }
    }
    folder_get(s,root,&entries,nil,context.temp_allocator) or_return
    records:=make([dynamic]Tree_Entry,context.temp_allocator)
    for x in entries {
        if x.address in was {continue}
        if x.kind!=.Folder {return .Corrupt}
        bring(data,x.address) or_return
        folder_get(s,x.address,&records,nil,context.temp_allocator) or_return
        for y in records {
            bring(data,y.address) or_return
            if y.kind!=.Conflict {
                if y.kind!=.File {return .Corrupt}
                continue
            }
            t:=terms_make(Term,context.temp_allocator)
            conflict_get(s,y.address,&t) or_return
            for list in ([2][]Term{t.adds[:],t.removes[:]}) {
                for term in list {if term.address!={} {bring(data,term.address) or_return}}
            }
        }
    }
    return .None
}

// Puts in the store what it lacks of the code root, from the packs of the
// workspace at folder, but what known, whole there, has too. Code_Lost when
// neither holds an object of it.
@(private)
code_import :: proc(s:^store.Store,folder:string,root,known:store.Hash) -> Error {
    Import :: struct {
        s:^store.Store,
        folder:string,
        packs:Nx_Packs,
        opened:bool,
        scratch:[]u8,
    }
    object :: proc(x:^Import,address:store.Hash,depth:int) -> Error {
        if depth>store.NODE_LEVEL_MAX {return .Corrupt}
        here:=store.chunk_here(x.s,address)
        buffer,me:=make([]u8,store.CHUNK_MAX)
        if me!=nil {return .Out_Of_Memory}
        defer delete(buffer)
        bytes:[]u8
        if here {
            e:store.Error
            if bytes,e=store.chunk_read(x.s,address,buffer);e!=.None {return store_error(e)}
        } else {
            ok:bool
            if bytes,ok=nx_pack_read(&x.packs,address,buffer);!ok {return .Code_Lost}
        }
        node,e:=store.node_parse(bytes)
        if e!=.None {return .Corrupt}
        // What it names first: a node here says all under it is, for whoever reads it.
        for child in node.entries {
            if node.level>0 {
                object(x,child.address,depth+1) or_return
            } else if !store.chunk_here(x.s,child.address) {
                leaf,ok:=nx_pack_read(&x.packs,child.address,x.scratch)
                if !ok {return .Code_Lost}
                store_error(store.chunk_put(x.s,child.address,leaf)) or_return
            }
        }
        return here?.None:store_error(store.chunk_put(x.s,address,bytes))
    }
    x:=Import{s=s,folder=folder,scratch=scratch_make()}
    error:=Error.None
    // nxc may join packs as they are listed: what it joined is in a new one.
    for _ in 0..<2 {
        error=nx_objects(s,root,known,&x,proc(data:rawptr,address:store.Hash) -> Error {
            x:=(^Import)(data)
            if object_whole(x.s,address,x.scratch) {return .None}
            if !x.opened {x.packs,x.opened=nx_packs_open(x.folder),true}
            return object(x,address,0)
        })
        if x.opened {nx_packs_close(&x.packs)}
        x.opened=false
        if error!=.Code_Lost {break}
    }
    return error
}

// Leaves in the packs of the workspace at folder every chunk of the code root
// they lack: packs of sibling, a workspace of the same disk, that hold some are
// linked, and the rest is written to new ones. Missing when the store lacks one.
@(private)
code_export :: proc(s:^store.Store,folder:string,root:store.Hash,sibling:string) -> Error {
    Export :: struct {
        s:^store.Store,
        scratch:[]u8,
        seen:map[store.Hash]struct{},
        chunks:[dynamic]store.Hash,
    }
    x:=Export{s=s,scratch=scratch_make(),seen=make(map[store.Hash]struct{},context.temp_allocator),chunks=make([dynamic]store.Hash,context.temp_allocator)}
    nx_objects(s,root,{},&x,proc(data:rawptr,address:store.Hash) -> Error {
        x:=(^Export)(data)
        return object_chunks(x.s,address,x.scratch,&x.seen,&x.chunks)
    }) or_return
    packs:=nx_packs_open(folder)
    defer nx_packs_close(&packs)
    folders:=NX_PACK_FOLDERS
    lacking:=make([dynamic]store.Hash,context.temp_allocator)
    for a in x.chunks {if a not_in packs.index {append(&lacking,a)}}
    if len(lacking)==0 {return .None}
    if os.make_directory_all(path_join(folder,folders[.Meta]))!=nil {return .Io}
    if sibling!="" && sibling!=folder {
        theirs:=nx_packs_open(sibling)
        defer nx_packs_close(&theirs)
        linked:=make([]bool,len(theirs.files),context.temp_allocator)
        kept:=0
        for a in lacking {
            at,held:=theirs.index[a]
            if held && !linked[at.pack] {
                path:=theirs.paths[at.pack]
                name:=path[strings.last_index_byte(path,'/')+1:]
                // One of data goes where packs of data are: its kind is in it.
                kind:Nx_Pack_Kind=strings.contains(path,folders[.Data])?.Data:.Meta
                to:=path_join(path_join(folder,folders[kind]),name)
                if kind==.Data {os.make_directory_all(path_join(folder,folders[.Data]))}
                linked[at.pack]=os.exists(to) || file_link(path,to)
            }
            if held && linked[at.pack] {continue}
            lacking[kept]=a
            kept+=1
        }
        resize(&lacking,kept)
    }
    for at:=0;at<len(lacking); {
        size,end:=size_of(Mpak_Head)+size_of(Mpak_Footer),at
        for end<len(lacking) {
            n,found:=chunk_size(s,lacking[end],x.scratch)
            if !found {return .Missing}
            n+=MPAK_RECORD+size_of(Mpak_Entry)
            if end>at && size+n>MPAK_TARGET {break}
            size+=n
            end+=1
        }
        nx_pack_write(s,path_join(folder,folders[.Meta]),lacking[at:end],size,x.scratch) or_return
        at=end
    }
    return .None
}

@(private)
chunk_size :: proc(s:^store.Store,address:store.Hash,scratch:[]u8) -> (size:int,found:bool) {
    bytes,e:=store.chunk_read(s,address,scratch)
    return len(bytes),e==.None
}

@(private)
nx_pack_write :: proc(s:^store.Store,folder:string,chunks:[]store.Hash,size:int,scratch:[]u8) -> Error {
    slice.sort_by(chunks,hash_less)
    data,me:=make([dynamic]u8,0,size)
    if me!=nil {return .Out_Of_Memory}
    defer delete(data)
    w:=Writer{data=data}
    head:=Mpak_Head{magic=MPAK_MAGIC,version=1,kind=.Meta}
    write_value(&w,head)
    entries:=make([dynamic]Mpak_Entry,0,len(chunks),context.temp_allocator)
    for a in chunks {
        bytes,e:=store.chunk_read(s,a,scratch)
        if e!=.None {return store_error(e)}
        write_value(&w,a)
        write_value(&w,u32(len(bytes)))
        append(&entries,Mpak_Entry{a,u64(len(w.data)),u32(len(bytes))})
        write_bytes(&w,bytes)
    }
    f:=Mpak_Footer{head=head,count=u32(len(entries)),index=u64(len(w.data)),index_size=u64(len(entries)*size_of(Mpak_Entry))}
    f.index_sum=store.address_of_bytes(slice.to_bytes(entries[:]))
    write_bytes(&w,slice.to_bytes(entries[:]))
    write_bytes(&w,mem.ptr_to_bytes(&f)[:size_of(f)-size_of(f.sum)])
    if w.failed {return .Out_Of_Memory}
    f.sum=store.address_of_bytes(w.data[:])
    write_value(&w,f.sum)
    if w.failed {return .Out_Of_Memory}
    data=w.data
    digits:[64]u8
    name:=strings.concatenate({store.hex(f.sum,&digits),MPAK_SUFFIX},context.temp_allocator)
    return file_replace(path_join(folder,name),w.data[:],false,durable=true)
}

// ---- .kai/nx

// What .kai/nx and .kai/nx-base said when a snapshot read them.
@(private)
Code_Disk :: struct {
    here:bool,       // .kai/nx is there
    code:store.Hash, // what it names; {} for none
    based:bool,
    base:store.Hash,
}

@(private)
code_file :: proc(path:string) -> (code:store.Hash,here:bool,error:Error) {
    bytes,e:=os.read_entire_file(path,context.temp_allocator)
    if e!=nil {return {},false,os.exists(path)?.Io:.None}
    ok:bool
    if code,ok=store.parse_hex(strings.trim_space(string(bytes)));!ok {return {},true,.Code_Lost}
    return code_read(code),true,.None
}

@(private)
code_disk :: proc(root:string) -> (d:Code_Disk,error:Error) {
    d.code,d.here=code_file(path_join(root,NX_FILE)) or_return
    e:Error
    // What Kai wrote and does not read says nothing.
    if d.base,d.based,e=code_file(path_join(root,NX_BASE_FILE));e!=.None {d.base,d.based=code_empty(),false}
    return d,.None
}

// Whether nxc wrote the code there since Kai did.
@(private)
code_edited :: proc "contextless" (d:^Code_Disk) -> bool {return d.here && !(d.based && d.code==d.base)}

// Brings into the store what nxc wrote since Kai did, for code_taken. One that
// neither holds is an error where Kai wrote .kai/nx before; where it never did
// the file is of no use to anyone, and lost says so.
@(private)
code_bring :: proc(w:^Workspace,d:^Code_Disk) -> (lost:bool,error:Error) {
    if !code_edited(d) || d.code=={} {return}
    error=code_import(w.repo.s,w.root,d.code,d.base)
    if error==.Code_Lost && !d.based {
        d.base,d.based=d.code,true // nothing of it is taken, as if Kai had left it
        return true,.None
    }
    return
}

// The code of a working copy whose commit has code: what nxc wrote since
// .kai/nx-base merged into it.
@(private)
code_taken :: proc(s:^store.Store,d:^Code_Disk,code:store.Hash) -> (merged:store.Hash,error:Error) {
    if !code_edited(d) {return code,.None}
    return code_merge3(s,d.based?d.base:code,code,d.code)
}

// Makes .kai/nx name code, whose objects it leaves where nxc reads them. d is
// what was there when the code was told: what nxc wrote since stays, for the
// next snapshot, over what it was told from. Missing when the store lacks some.
@(private)
code_checkout :: proc(w:^Workspace,code:store.Hash,d:Code_Disk) -> Error {
    w.code_conflicts=0
    if code_conflicts_count(w.repo.s,code)>0 {
        held:=make([dynamic]Code_Conflict,context.temp_allocator)
        code_conflicts(w.repo.s,code,&held) or_return
        w.code_conflicts=len(held)
    }
    file,note:=path_join(w.root,NX_FILE),path_join(w.root,NX_BASE_FILE)
    if code=={} {
        if !d.here && !d.based {return .None}
    } else if d.here && d.code==code && d.based && d.base==code {
        return .None
    }
    lock:=nx_lock(w.root) or_return
    defer lock_release(&lock)
    now,here:=code_file(file) or_return
    if here!=d.here || now!=d.code {return code_note(note,d.code)}
    if code=={} {
        for path in ([2]string{file,note}) {
            if e:=os.remove(path);e!=nil && e!=.Not_Exist {return .Io}
        }
        return .None
    }
    if !(here && now==code) {
        code_export(w.repo.s,w.root,code,w.options.sibling) or_return
        code_note(file,code) or_return
    }
    return code_note(note,code)
}

@(private)
code_note :: proc(path:string,code:store.Hash) -> Error {
    digits:[64]u8
    text:=strings.concatenate({store.hex(code=={}?code_empty():code,&digits),"\n"},context.temp_allocator)
    return file_replace(path,transmute([]u8)text,false,durable=true)
}

// The lock of nxc on the packs of the workspace at root: Locked while it works there.
@(private)
nx_lock :: proc(root:string) -> (lock:Lock,error:Error) {
    start:=time.tick_now()
    for {
        lock,error=folder_lock(path_join(root,STATE_FOLDER))
        if error!=.Locked || time.tick_since(start)>=WORKSPACE_WAIT {return}
        time.sleep(2*time.Millisecond)
    }
}

// Writes the code of the working commit in the folder. What nxc wrote since the
// last snapshot stays for the next one, which merges it.
@(private)
workspace_code :: proc(w:^Workspace) -> Error {
    d,e:=code_disk(w.root)
    if e==.Code_Lost || code_edited(&d) {return .None}
    e or_return
    return code_write(w,repo_code(&w.repo,repo_working(&w.repo)) or_return,d)
}

// code_checkout that says in w.waiting what it lacks or waits for: the next
// snapshot tries again.
@(private)
code_write :: proc(w:^Workspace,code:store.Hash,d:Code_Disk) -> Error {
    e:=code_checkout(w,code,d)
    #partial switch e {
    case .Missing:
        return text_set(w,&w.waiting,"the Nexus code of the commit is not all on this machine: kai pull brings it")
    case .Locked:
        return text_set(w,&w.waiting,"nxc is working in this folder, so "+NX_FILE+" still names the code before: it is written once nxc ends")
    }
    return e
}

// Says the code of the folder came from code, as workspace_from does of its files.
@(private)
code_from :: proc(w:^Workspace,code:store.Hash) -> Error {
    d:=code_disk(w.root) or_return
    if !d.here && !d.based {return .None}
    return code_note(path_join(w.root,NX_BASE_FILE),code)
}

// The code the folder at root has now, read with no lock: what nxc wrote, or
// what Kai left. said false when nothing tells.
code_on_disk :: proc(root:string) -> (code:store.Hash,said:bool) {
    d,e:=code_disk(root)
    if e!=.None {return {},true}
    if d.here {return d.code,true}
    return d.base,d.based
}

// Removes what nxc keeps in the folder of the workspace at root, each file by
// its name: what of it a commit holds is in the store.
@(private)
nx_remove :: proc(root:string) {
    state:=path_join(root,STATE_FOLDER)
    for name in NX_FILES {os.remove(path_join(state,name))}
    packs:=path_join(root,NX_PACKS)
    if info,e:=os.lstat(packs,context.temp_allocator);e==nil && info.type!=.Directory {
        os.remove(packs) // a link to packs of another folder
        return
    }
    folders:=NX_PACK_FOLDERS
    for folder in folders {
        at:=path_join(root,folder)
        listed,_:=base.folder_list(at,context.temp_allocator)
        for entry in listed {
            if entry.kind==.File && (strings.has_suffix(entry.name,MPAK_SUFFIX) || strings.has_suffix(entry.name,TEMP_SUFFIX)) {os.remove(path_join(at,entry.name))}
        }
        os.remove(at)
    }
    for name in ([3]string{"/local","/tmp",""}) {os.remove(strings.concatenate({packs,name},context.temp_allocator))}
}
