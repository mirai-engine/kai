package kai

import "core:mem"
import "core:slice"
import "core:strings"
import "kai:store"

// The code of Nexus Lang inside a commit (ATTACHED_NEXUS_CODE), as os/kai of
// Nexus reads and merges it: a folder with one folder per module, "m-" and its
// name. In it m describes the module, and each declaration is two records named
// by its DefId in hex: what it does and, with .p after it, how it is shown. A
// module may hold those pairs in one record instead, d, which packs them by
// DefId. A merge of both gives the same root as Nexus does, so either client
// reads what the other merged.
//
// A commit that attaches no code has that of its parents: whoever wrote it knew
// nothing of it. One whose code is taken away attaches the folder of nothing
// (code_empty). Kai reads {} for none, whichever way it is said.
//
// Of a record it reads the head, {NXAS, kind u8, 1, 0, 0, parts u32}, and the
// bounds of each part, {tag u8, id, bytes}, where a number is LEB128. What a
// part says is known for a few of them (the tags below), the rest are bytes.

CODE_PATH :: STATE_FOLDER+"/nx" // what names the code of a workspace where a path is asked or shown
CODE_PREFIX :: "nx:"            // before the name of a declaration where a path is: no path holds a colon

@(private) NX_RECORD_MAX :: 64<<20
@(private) NX_GROUP_MAX :: 32<<20
@(private) NX_MODULE :: "m-"
@(private) NX_HEAD :: "m"
@(private) NX_GROUP :: "d"
@(private) NX_SHOWN :: ".p"
@(private) NX_GROUP_TAG :: u8(35)

// The tags a merge reads. From NX_NAME on a part is of how it is shown.
@(private) NX_OWNER :: u8(1)
@(private) NX_TREE :: u8(2)
@(private) NX_ORDER :: u8(3)
@(private) NX_RETIRED :: u8(4)
@(private) NX_NAME :: u8(16)
@(private) NX_PLACE :: u8(17)
@(private) NX_NAMES :: u8(20)
@(private) NX_LAYOUT :: u8(21)

@(private)
Nx_Kind :: enum u8 {Decl=10,Type=11,Module=12,Present=13}

@(private)
Nx_Head :: struct #packed {
    magic:u32,
    kind:Nx_Kind,
    version:u8,
    reserved:u16,
    parts:u32,
}

@(private)
Nx_Part :: struct {
    tag:u8,
    id:int,
    data:[]u8,
}

// What a declaration does and how it is shown: a declaration is always both.
Nx_Pair :: struct {record,present:[]u8}

// One version of a declaration, or a module: the parts of its records in order.
@(private)
Nx_Side :: struct {
    kind:Nx_Kind,
    parts:[]Nx_Part,
}

// An entry of a module. bytes: those of a record the group holds, which the
// store has under no address of its own until nx_slot_put.
@(private)
Nx_Slot :: struct {
    entry:Tree_Entry,
    bytes:[]u8,
}

@(private)
Nx_Module :: map[string]Nx_Slot

// The address of the folder of nothing: the code of a commit that has none
// where its parents have some.
code_empty :: proc "contextless" () -> store.Hash {
    groups:=[1]store.Group{{}}
    meta:[size_of(Meta)+size_of(Totals)]u8
    head:=object_meta(.Folder)
    copy(meta[:],head[:])
    buffer:[size_of(store.Node)+size_of(store.Group)+size_of(meta)]u8
    bytes,_:=store.node_encode(buffer[:],0,nil,groups[:],meta[:])
    return store.address_of_bytes(bytes)
}

// code, or {} when it says none.
@(private)
code_read :: proc "contextless" (code:store.Hash) -> store.Hash {return code==code_empty()?{}:code}

// ---- Records

@(private)
number_read :: proc(r:^Reader) -> int {
    n:u64
    for k in 0..<10 {
        c:=read_value(r,u8)
        if r.short {return 0}
        n|=u64(c&127)<<uint(7*k)
        if c>=128 {continue}
        if k>0 && c==0 || k==9 && c>1 {break}
        return int(n)
    }
    r.short=true
    return 0
}

// A count of bytes that follow, never more than there are.
@(private)
count_read :: proc(r:^Reader) -> int {
    n:=number_read(r)
    if n<0 || n>len(r.data)-r.at {r.short=true}
    return r.short?0:n
}

@(private)
number_write :: proc(w:^Writer,n:int) {
    rest:=u64(n)
    for rest>=128 {
        write_value(w,u8(rest&127|128))
        rest>>=7
    }
    write_value(w,u8(rest))
}

// The parts of the record bytes, which they point into, in the temp allocator:
// each tag and id once and in order, and nothing past them.
@(private)
nx_parts :: proc(bytes:[]u8) -> (parts:[]Nx_Part,error:Error) {
    r:=Reader{data=bytes}
    head:=read_value(&r,Nx_Head)
    if r.short || head.magic!=ATTACHED_NEXUS_CODE || head.version!=1 || head.reserved!=0 {return nil,.Corrupt}
    out:=make([dynamic]Nx_Part,context.temp_allocator)
    for _ in 0..<head.parts {
        p:=Nx_Part{tag=read_value(&r,u8)}
        p.id=number_read(&r)
        p.data=read_bytes(&r,count_read(&r))
        if r.short || p.id<0 {return nil,.Corrupt}
        if n:=len(out);n>0 && !part_before(out[n-1],p) {return nil,.Corrupt}
        if _,e:=append(&out,p);e!=nil {return nil,.Out_Of_Memory}
    }
    if r.at!=len(bytes) {return nil,.Corrupt}
    return out[:],.None
}

@(private)
part_before :: proc "contextless" (a,b:Nx_Part) -> bool {return a.tag<b.tag || a.tag==b.tag && a.id<b.id}

@(private)
nx_record :: proc(kind:Nx_Kind,parts:[]Nx_Part) -> (bytes:[]u8,error:Error) {
    w:=writer_make(context.temp_allocator)
    write_value(&w,Nx_Head{magic=ATTACHED_NEXUS_CODE,kind=kind,version=1,parts=u32(len(parts))})
    for p in parts {
        write_value(&w,p.tag)
        number_write(&w,p.id)
        number_write(&w,len(p.data))
        write_bytes(&w,p.data)
    }
    if w.failed {return nil,.Out_Of_Memory}
    return w.data[:],.None
}

@(private)
nx_kind :: proc(bytes:[]u8) -> (kind:Nx_Kind,error:Error) {
    if len(bytes)<size_of(Nx_Head) || bytes[4]<u8(min(Nx_Kind)) || bytes[4]>u8(max(Nx_Kind)) {return nil,.Corrupt}
    return Nx_Kind(bytes[4]),.None
}

@(private)
nx_meta :: proc "contextless" (kind:Nx_Kind) -> [size_of(Meta)]u8 {
    return transmute([size_of(Meta)]u8)Meta{magic=KAI_MAGIC,kind=Object_Kind(u8(kind)),version=1}
}

// The bytes of the record at address, in the temp allocator.
@(private)
nx_get :: proc(s:^store.Store,address:store.Hash) -> (bytes:[]u8,error:Error) {
    o,open:=store.object_open(s,address)
    if open!=.None {return nil,store_error(open)}
    meta:=store.object_meta(&o)
    head:Meta
    sound:=len(meta)==size_of(Meta)
    if sound {head=(^Meta)(raw_data(meta))^}
    store.object_close(&o)
    if !sound || head.magic!=KAI_MAGIC {return nil,.Corrupt}
    bytes=file_bytes(s,address,context.temp_allocator,NX_RECORD_MAX) or_return
    kind:=nx_kind(bytes) or_return
    if u8(kind)!=u8(head.kind) {return nil,.Corrupt}
    return
}

// Puts a record: its entry, named name. With no store, the entry alone.
@(private)
nx_put :: proc(s:^store.Store,bytes:[]u8,name:string) -> (entry:Tree_Entry,error:Error) {
    meta:=nx_meta(nx_kind(bytes) or_return)
    entry={name=name,kind=.File,size=u64(len(bytes)),files=1,id=file_id_at({},name)}
    if s==nil && len(bytes)<store.CHUNK_MIN {
        // One chunk under one node, as the writer cuts it, without its window.
        entries:=[1]store.Entry{{address=store.address_of_bytes(bytes),size=u64(len(bytes))}}
        groups:=[1]store.Group{{count=1}}
        buffer:[size_of(store.Node)+size_of(store.Entry)+size_of(store.Group)+size_of(Meta)]u8
        node,e:=store.node_encode(buffer[:],0,entries[:],groups[:],meta[:])
        entry.address=store.address_of_bytes(node)
        return entry,store_error(e)
    }
    entry.address=object_put_meta(s,bytes,meta[:]) or_return
    return
}

// ---- The group of a module

// The bytes a group packs: a run of literals and, but after the last, how far
// back its copy starts (u16) and its length less 4. The window is the group.
@(private)
nx_expand :: proc(packed:[]u8,size:int) -> (bytes:[]u8,error:Error) {
    if size<0 || size>NX_GROUP_MAX || size>len(packed)*1024 {return nil,.Corrupt}
    made,me:=make([]u8,size,context.temp_allocator)
    if me!=nil {return nil,.Out_Of_Memory}
    r:=Reader{data=packed}
    at:=0
    for {
        run:=read_bytes(&r,count_read(&r))
        if r.short || len(run)>size-at {return nil,.Corrupt}
        at+=copy(made[at:],run)
        if r.at==len(packed) && at==size {return made,.None}
        back:=int(read_value(&r,u16))
        more:=number_read(&r)
        if r.short || more<0 || back<=0 || back>at || more>size-at-4 {return nil,.Corrupt}
        for _ in 0..<more+4 { // the copy may read what it writes
            made[at]=made[at-back]
            at+=1
        }
    }
}

@(private)
Nx_Grouped :: struct {
    id:[16]u8,
    using pair:Nx_Pair,
}

// The pairs of the record d of a module, sorted by DefId, in the temp allocator.
@(private)
nx_ungroup :: proc(bytes:[]u8) -> (pairs:[]Nx_Grouped,error:Error) {
    if (nx_kind(bytes) or_return)!=.Module {return nil,.Corrupt}
    parts:=nx_parts(bytes) or_return
    if len(parts)!=1 || parts[0].tag!=NX_GROUP_TAG || parts[0].id!=0 || len(parts[0].data)<4 {return nil,.Corrupt}
    size:=(^u32le)(raw_data(parts[0].data))^
    data:=nx_expand(parts[0].data[4:],int(size)) or_return
    out:=make([dynamic]Nx_Grouped,context.temp_allocator)
    r:=Reader{data=data}
    for r.at<len(data) {
        x:=Nx_Grouped{id=read_value(&r,[16]u8)}
        x.record=read_bytes(&r,count_read(&r))
        x.present=read_bytes(&r,count_read(&r))
        if r.short {return nil,.Corrupt}
        if n:=len(out);n>0 && mem.compare(out[n-1].id[:],x.id[:])>=0 {return nil,.Corrupt}
        does,shows:=nx_kind(x.record) or_return,nx_kind(x.present) or_return
        if does!=.Decl && does!=.Type || shows!=.Present {return nil,.Corrupt}
        if _,e:=append(&out,x);e!=nil {return nil,.Out_Of_Memory}
    }
    return out[:],.None
}

// The entries of the folder of a module by name, in the temp allocator, with
// those of its group as if each had its own; none for a zero address. whole
// false leaves the group as it is.
@(private)
nx_module :: proc(s:^store.Store,address:store.Hash,whole:=true) -> (m:Nx_Module,error:Error) {
    m=make(Nx_Module,context.temp_allocator)
    if address=={} {return}
    entries:=make([dynamic]Tree_Entry,context.temp_allocator)
    folder_get(s,address,&entries,nil,context.temp_allocator) or_return
    for e in entries {m[e.name]={entry=e}}
    group,grouped:=m[NX_GROUP]
    if !grouped || !whole {return}
    delete_key(&m,NX_GROUP)
    for x in nx_ungroup(nx_get(s,group.entry.address) or_return) or_return {
        id:=x.id
        name:=hex_text(id[:],make([]u8,32,context.temp_allocator))
        shown:=strings.concatenate({name,NX_SHOWN},context.temp_allocator)
        if name in m || shown in m {return m,.Corrupt}
        m[name]={nx_put(nil,x.record,name) or_return,x.record}
        m[shown]={nx_put(nil,x.present,shown) or_return,x.present}
    }
    return
}

@(private)
nx_slot_put :: proc(s:^store.Store,slot:Nx_Slot,out:^[dynamic]Tree_Entry) -> Error {
    if slot.bytes!=nil {nx_put(s,slot.bytes,slot.entry.name) or_return}
    _,e:=append(out,slot.entry)
    return e==nil?.None:.Out_Of_Memory
}

@(private)
nx_folder_put :: proc(s:^store.Store,entries:[]Tree_Entry,name:string) -> (entry:Tree_Entry,error:Error) {
    slice.sort_by(entries,proc(a,b:Tree_Entry) -> bool {return a.name<b.name})
    entry=folder_put(s,entries) or_return
    entry.name=name
    return
}

@(private)
nx_declared :: proc "contextless" (name:string) -> bool {return len(name)==32}

@(private)
nx_shown :: proc(name:string) -> string {return strings.concatenate({name,NX_SHOWN},context.temp_allocator)}

@(private)
nx_same :: proc(a,b:^Nx_Module,name:string) -> bool {return a[name].entry.address==b[name].entry.address}

// Whether both modules hold the declaration name alike, or neither does.
@(private)
nx_alike :: proc(a,b:^Nx_Module,name,shown:string) -> bool {return nx_same(a,b,name) && nx_same(a,b,shown)}

// ---- Merging a declaration

@(private)
nx_side :: proc(pair:Nx_Pair) -> (side:Nx_Side,error:Error) {
    side.kind=nx_kind(pair.record) or_return
    does,shows:=nx_parts(pair.record) or_return,nx_parts(pair.present) or_return
    for p in does {if p.tag>=NX_NAME {return {},.Corrupt}}
    for p in shows {if p.tag<NX_NAME {return {},.Corrupt}}
    joined,e:=slice.concatenate([][]Nx_Part{does,shows},context.temp_allocator)
    if e!=nil {return {},.Out_Of_Memory}
    side.parts=joined
    return
}

@(private)
part_of :: proc(s:^Nx_Side,tag:u8,id:int) -> (data:[]u8,held:bool) {
    at,found:=slice.binary_search_by(s.parts,Nx_Part{tag=tag,id=id},proc(p,q:Nx_Part) -> slice.Ordering {
        return part_before(p,q)?.Less:part_before(q,p)?.Greater:.Equal
    })
    if !found {return nil,false}
    return s.parts[at].data,true
}

@(private)
part_same :: proc(a,b:^Nx_Side,tag:u8,id:int) -> bool {
    x,held:=part_of(a,tag,id)
    y,other:=part_of(b,tag,id)
    return held==other && slice.equal(x,y)
}

// The tree of a function or a field, the names inside and its comments go
// together: the last two count places of the first. One of them is taken with
// the others, whole from a side.
@(private)
unit_same :: proc(a,b:^Nx_Side,tag:u8,id:int) -> bool {
    if tag!=NX_TREE && tag!=NX_NAMES && tag!=NX_LAYOUT {return part_same(a,b,tag,id)}
    return part_same(a,b,NX_TREE,id) && part_same(a,b,NX_NAMES,id) && part_same(a,b,NX_LAYOUT,id)
}

// The members of a type both sides changed: ours, without what theirs took
// away, and what theirs added behind what it had before it.
@(private)
order_join :: proc(base,ours,theirs:[]u32le) -> []u32le {
    out:=make([dynamic]u32le,context.temp_allocator)
    for x in ours {
        if slice.contains(theirs,x) || !slice.contains(base,x) {append(&out,x)}
    }
    for x,i in theirs {
        if slice.contains(base,x) || slice.contains(out[:],x) {continue}
        at:=0
        #reverse for before in theirs[:i] {
            if k,held:=slice.linear_search(out[:],before);held {
                at=k+1
                break
            }
        }
        inject_at(&out,at,x)
    }
    return out[:]
}

// The two sides of a declaration merged part by part: merged false when both
// changed the same part apart. Of its place in a file ours stays.
@(private)
nx_merge :: proc(base,ours,theirs:Nx_Pair) -> (pair:Nx_Pair,merged:bool,error:Error) {
    b,o,t:=nx_side(base) or_return,nx_side(ours) or_return,nx_side(theirs) or_return
    if o.kind!=t.kind {return}
    does,shows:=make([dynamic]Nx_Part,context.temp_allocator),make([dynamic]Nx_Part,context.temp_allocator)
    for i,k:=0,0;i<len(o.parts) || k<len(t.parts); {
        p:Nx_Part
        if k==len(t.parts) || i<len(o.parts) && part_before(o.parts[i],t.parts[k]) {
            p=o.parts[i]
            i+=1
        } else {
            p=t.parts[k]
            if i<len(o.parts) && !part_before(p,o.parts[i]) {i+=1}
            k+=1
        }
        from:=&o
        if !unit_same(&o,&t,p.tag,p.id) {
            if unit_same(&o,&b,p.tag,p.id) {
                from=&t
            } else if !unit_same(&t,&b,p.tag,p.id) {
                if p.tag==NX_ORDER || p.tag==NX_RETIRED {
                    lists:[3][]u32le
                    for side,n in ([3]^Nx_Side{&b,&o,&t}) {
                        data,_:=part_of(side,p.tag,p.id)
                        lists[n]=slice.reinterpret([]u32le,data[:len(data)/4*4])
                    }
                    list:=order_join(lists[0],lists[1],lists[2])
                    if p.tag==NX_RETIRED {slice.sort(list)}
                    if len(list)>0 {append(&does,Nx_Part{p.tag,p.id,slice.to_bytes(list)})}
                    continue
                }
                if p.tag!=NX_PLACE {return}
            }
        }
        if data,held:=part_of(from,p.tag,p.id);held {append(p.tag<NX_NAME?&does:&shows,Nx_Part{p.tag,p.id,data})}
    }
    pair.record=nx_record(o.kind,does[:]) or_return
    pair.present=nx_record(.Present,shows[:]) or_return
    return pair,true,.None
}

// The records m of a module merged: its files and its imports, each on its own.
// One both sides changed apart stays as ours has it, as nothing there runs.
@(private)
nx_merge_head :: proc(base,ours,theirs:[]u8) -> (bytes:[]u8,error:Error) {
    sides:[3]Nx_Side
    for from,n in ([3][]u8{base,ours,theirs}) {sides[n].parts=nx_parts(from) or_return}
    b,o,t:=&sides[0],&sides[1],&sides[2]
    out:=make([dynamic]Nx_Part,context.temp_allocator)
    for i,k:=0,0;i<len(o.parts) || k<len(t.parts); {
        if k==len(t.parts) || i<len(o.parts) && part_before(o.parts[i],t.parts[k]) {
            p:=o.parts[i]
            i+=1
            if !part_same(o,b,p.tag,p.id) {append(&out,p)} // new here; else theirs took it away
            continue
        }
        p:=t.parts[k]
        k+=1
        if i<len(o.parts) && !part_before(p,o.parts[i]) {
            append(&out,part_same(o,b,p.tag,p.id)?p:o.parts[i])
            i+=1
        } else if !part_same(t,b,p.tag,p.id) {
            append(&out,p)
        }
    }
    return nx_record(.Module,out[:])
}

// ---- Merging code

// The code of base, ours and theirs merged, {} for none of any. Changes of two
// declarations, or of two parts of a type, never conflict: a declaration both
// sides changed apart is a conflict in it and in no other. A module or a
// declaration one side took away and the other changed stays.
code_merge3 :: proc(s:^store.Store,base,ours,theirs:store.Hash) -> (code:store.Hash,error:Error) {
    b,o,t:=code_read(base),code_read(ours),code_read(theirs)
    if o==t || t==b {return o,.None}
    if o==b {return t,.None}
    was,mine,other:=nx_module(s,b,false) or_return,nx_module(s,o,false) or_return,nx_module(s,t,false) or_return
    out:=make([dynamic]Tree_Entry,context.temp_allocator)
    for side in ([2]^Nx_Module{&mine,&other}) {
        for name,slot in side {
            if side==&other && name in mine {continue}
            if slot.entry.kind!=.Folder || !strings.has_prefix(name,NX_MODULE) || len(name)==len(NX_MODULE) {return {},.Corrupt}
            x,y,z:=mine[name].entry,other[name].entry,was[name].entry
            keep:=x
            switch {
            case x.address==y.address || y.address==z.address:
            case x.address==z.address || x.address=={}: keep=y
            case y.address=={}:
            case: keep=nx_module_merge(s,z.address,x.address,y.address,name) or_return
            }
            if keep.address=={} {continue}
            if _,e:=append(&out,keep);e!=nil {return {},.Out_Of_Memory}
        }
    }
    root:=nx_folder_put(s,out[:],"") or_return
    return code_read(root.address),.None
}

@(private)
nx_module_merge :: proc(s:^store.Store,base,ours,theirs:store.Hash,name:string) -> (module:Tree_Entry,error:Error) {
    b,o,t:=nx_module(s,base) or_return,nx_module(s,ours) or_return,nx_module(s,theirs) or_return
    out:=make([dynamic]Tree_Entry,context.temp_allocator)
    for side in ([2]^Nx_Module{&o,&t}) {
        for def in side {
            if !nx_declared(def) || side==&t && def in o {continue}
            shown:=nx_shown(def)
            mine,other:=def in o && shown in o,def in t && shown in t
            from:=&o
            switch {
            case mine && other:
                if !nx_alike(&o,&t,def,shown) {
                    if nx_alike(&o,&b,def,shown) {
                        from=&t
                    } else if !nx_alike(&t,&b,def,shown) {
                        nx_declaration_merge(s,&b,&o,&t,def,shown,&out) or_return
                        continue
                    }
                }
            case mine: if nx_alike(&o,&b,def,shown) {continue} // theirs took it away
            case other:
                if nx_alike(&t,&b,def,shown) {continue}
                from=&t
            case: return {},.Corrupt
            }
            nx_slot_put(s,from[def],&out) or_return
            nx_slot_put(s,from[shown],&out) or_return
        }
    }
    mine,other:=o[NX_HEAD] or_else {},t[NX_HEAD] or_else {}
    if mine.entry.address=={} || other.entry.address=={} {return {},.Corrupt}
    head:=mine.entry
    if head.address!=other.entry.address {
        before:=nx_record(.Module,nil) or_return
        if was,held:=b[NX_HEAD];held {before=nx_get(s,was.entry.address) or_return}
        joined:=nx_merge_head(before,nx_get(s,head.address) or_return,nx_get(s,other.entry.address) or_return) or_return
        head=nx_put(s,joined,NX_HEAD) or_return
    }
    if _,e:=append(&out,head);e!=nil {return {},.Out_Of_Memory}
    return nx_folder_put(s,out[:],name)
}

@(private)
nx_slot_bytes :: proc(s:^store.Store,slot:Nx_Slot) -> (bytes:[]u8,error:Error) {
    if slot.bytes!=nil {return slot.bytes,.None}
    return nx_get(s,slot.entry.address)
}

@(private)
nx_declaration_merge :: proc(s:^store.Store,b,o,t:^Nx_Module,def,shown:string,out:^[dynamic]Tree_Entry) -> Error {
    plain:=true
    for side in ([3]^Nx_Module{b,o,t}) {
        for part in ([2]string{def,shown}) {plain&&=side[part].entry.kind!=.Conflict}
    }
    if plain {
        before:=Nx_Pair{nx_record(.Decl,nil) or_return,nx_record(.Present,nil) or_return}
        if slot,held:=b[def];held {before.record=nx_slot_bytes(s,slot) or_return}
        if slot,held:=b[shown];held {before.present=nx_slot_bytes(s,slot) or_return}
        ours:=Nx_Pair{nx_slot_bytes(s,o[def]) or_return,nx_slot_bytes(s,o[shown]) or_return}
        theirs:=Nx_Pair{nx_slot_bytes(s,t[def]) or_return,nx_slot_bytes(s,t[shown]) or_return}
        pair,merged:=nx_merge(before,ours,theirs) or_return
        if merged {
            does,shows:=nx_put(s,pair.record,def) or_return,nx_put(s,pair.present,shown) or_return
            _,e:=append(out,does,shows)
            return e==nil?.None:.Out_Of_Memory
        }
    }
    // Both versions whole: the two records of each stay together.
    for part in ([2]string{def,shown}) {
        terms:=terms_make(Term,context.temp_allocator)
        for side in ([2]^Nx_Module{o,t}) {
            slot:=side[part]
            inner:=terms_make(Term,context.temp_allocator)
            if slot.entry.kind==.Conflict {conflict_get(s,slot.entry.address,&inner) or_return} else {
                if slot.bytes!=nil {nx_put(s,slot.bytes,part) or_return}
                append(&inner.adds,term_of(slot.entry))
            }
            for x in inner.adds {
                if x.address!={} && !slice.contains(terms.adds[:],x) {append(&terms.adds,x)}
            }
        }
        entry:Tree_Entry
        switch len(terms.adds) {
        case 0: return .Corrupt
        case 1: entry={kind=.File,address=terms.adds[0].address,size=terms.adds[0].size,files=1}
        case:
            if len(terms.adds)>CONFLICT_SIDES_MAX {return .Too_Large}
            for _ in 1..<len(terms.adds) {append(&terms.removes,Term{})}
            entry=conflict_put(s,&terms) or_return
        }
        entry.name,entry.id=part,file_id_at({},part)
        if _,e:=append(out,entry);e!=nil {return .Out_Of_Memory}
    }
    return .None
}

// ---- What the code holds, for whoever shows it

// What changed of a module or of a declaration of one.
Code_Change :: struct {
    module:string,
    name:string, // of the declaration, after its type's; "" the module itself
    id:string,   // its DefId in hex; "" the module itself
    mark:u8,     // A, D or M, P when only how it is shown changed, C in conflict
}

// A declaration with two versions or more nobody chose from.
Code_Conflict :: struct {
    path:string, // CODE_PREFIX and its name, with @ and its DefId when another has the same: what kai resolve takes
    module,name,id:string,
    sides:int,
}

// The bytes of a record, or those of the first version of one in conflict.
@(private)
nx_first :: proc(s:^store.Store,slot:Nx_Slot) -> (bytes:[]u8,error:Error) {
    if slot.entry.kind!=.Conflict {return nx_slot_bytes(s,slot)}
    t:=terms_make(Term,context.temp_allocator)
    conflict_get(s,slot.entry.address,&t) or_return
    for x in t.adds {if x.address!={} {return nx_get(s,x.address)}}
    return nil,.Corrupt
}

// How the declaration def of m is called, after its type's name, in the temp
// allocator: the start of its DefId when it has no name.
@(private)
nx_name :: proc(s:^store.Store,m:^Nx_Module,def:string,owned:=true) -> (name:string,error:Error) {
    for p in nx_parts(nx_first(s,m[nx_shown(def)]) or_return) or_return {
        if p.tag==NX_NAME {name=strings.clone(string(p.data),context.temp_allocator)}
    }
    if name=="" {name=def[:8]}
    if !owned {return}
    for p in nx_parts(nx_first(s,m[def]) or_return) or_return {
        if p.tag!=NX_OWNER || len(p.data)!=16 {continue}
        owner:=hex_text(p.data,make([]u8,32,context.temp_allocator))
        if owner==def || owner not_in m {continue}
        name=strings.concatenate({nx_name(s,m,owner,false) or_return,".",name},context.temp_allocator)
    }
    return
}

// What changed from the code a to b, appended to out by module and name, in the
// temp allocator. A module that came or went is one change.
code_diff :: proc(s:^store.Store,a,b:store.Hash,out:^[dynamic]Code_Change) -> Error {
    a,b:=code_read(a),code_read(b)
    if a==b {return .None}
    from,to:=nx_module(s,a,false) or_return,nx_module(s,b,false) or_return
    first:=len(out)
    for side in ([2]^Nx_Module{&from,&to}) {
        for name,slot in side {
            if side==&to && name in from || from[name].entry.address==to[name].entry.address {continue}
            if slot.entry.kind!=.Folder || !strings.has_prefix(name,NX_MODULE) {return .Corrupt}
            module:=name[len(NX_MODULE):]
            if name not_in from || name not_in to {
                append(out,Code_Change{module=module,mark=side==&to?'A':'D'})
                continue
            }
            was,now:=nx_module(s,from[name].entry.address) or_return,nx_module(s,to[name].entry.address) or_return
            before:=len(out)
            for half in ([2]^Nx_Module{&was,&now}) {
                for def in half {
                    shown:=nx_shown(def)
                    if !nx_declared(def) || half==&now && def in was || nx_alike(&was,&now,def,shown) {continue}
                    x:=Code_Change{module=module,id=def,mark='M'}
                    holds:=half
                    switch {
                    case def not_in was: x.mark='A'
                    case def not_in now: x.mark='D'
                    case:
                        holds=&now
                        if nx_same(&was,&now,def) {x.mark='P'}
                    }
                    if now[def].entry.kind==.Conflict || now[shown].entry.kind==.Conflict {x.mark='C'}
                    x.name=nx_name(s,holds,def) or_return
                    if _,e:=append(out,x);e!=nil {return .Out_Of_Memory}
                }
            }
            // Its files or its imports alone.
            if len(out)==before && !nx_same(&was,&now,NX_HEAD) {append(out,Code_Change{module=module,mark='M'})}
        }
    }
    slice.sort_by(out[first:],proc(x,y:Code_Change) -> bool {
        if x.module!=y.module {return x.module<y.module}
        return x.name<y.name || x.name==y.name && x.id<y.id
    })
    return .None
}

// The mark of a whole code that went from a to b, as diff_mark of a file; 0 when it did not change.
code_mark :: proc(s:^store.Store,a,b:store.Hash) -> (mark:u8) {
    a,b:=code_read(a),code_read(b)
    switch {
    case a==b: return 0
    case a=={}: mark='A'
    case b=={}: return 'D'
    case: mark='M'
    }
    return code_conflicts_count(s,b)>0?'C':mark
}

// How many records of the code are in conflict, from its root alone: 0 when it is none or is not here.
code_conflicts_count :: proc(s:^store.Store,code:store.Hash) -> u32 {
    if code=={} {return 0}
    totals,_:=tree_totals(s,code)
    return totals.conflicts
}

// The declarations of the code in conflict, by module and name, appended to
// out, in the temp allocator.
code_conflicts :: proc(s:^store.Store,code:store.Hash,out:^[dynamic]Code_Conflict) -> Error {
    if code_conflicts_count(s,code)==0 {return .None}
    first:=len(out)
    for name,slot in nx_module(s,code,false) or_return {
        if slot.entry.conflicts==0 {continue}
        m:=nx_module(s,slot.entry.address) or_return
        for def in m {
            if !nx_declared(def) {continue}
            sides:=0
            for part in ([2]string{def,nx_shown(def)}) {
                if m[part].entry.kind!=.Conflict {continue}
                t:=terms_make(Term,context.temp_allocator)
                conflict_get(s,m[part].entry.address,&t) or_return
                sides=max(sides,len(t.adds))
            }
            if sides==0 {continue}
            x:=Code_Conflict{module=name[len(NX_MODULE):],id=def,sides=sides}
            x.name=nx_name(s,&m,def) or_return
            x.path=strings.concatenate({CODE_PREFIX,x.module,".",x.name},context.temp_allocator)
            if _,e:=append(out,x);e!=nil {return .Out_Of_Memory}
        }
    }
    found:=out[first:]
    slice.sort_by(found,proc(x,y:Code_Conflict) -> bool {return x.path<y.path || x.path==y.path && x.id<y.id})
    for &x,i in found {
        // The one before it may be told by its id already.
        twin:=i+1<len(found) && found[i+1].path==x.path
        if !twin && i>0 {twin=found[i-1].module==x.module && found[i-1].name==x.name}
        if twin {x.path=strings.concatenate({x.path,"@",x.id},context.temp_allocator)}
    }
    return .None
}

// The code with the declarations in conflict ids take their first version, or
// with theirs the last; every one when ids is nil.
code_resolve :: proc(s:^store.Store,code:store.Hash,ids:[]string,theirs:bool) -> (resolved:store.Hash,error:Error) {
    root:=nx_module(s,code,false) or_return
    modules:=make([dynamic]Tree_Entry,context.temp_allocator)
    for name,slot in root {
        module:=slot.entry
        if module.conflicts>0 {
            entries:=make([dynamic]Tree_Entry,context.temp_allocator)
            for part,held in nx_module(s,module.address,false) or_return {
                e:=held.entry
                if e.kind==.Conflict && (ids==nil || slice.contains(ids,part[:min(len(part),32)])) {
                    t:=terms_make(Term,context.temp_allocator)
                    conflict_get(s,e.address,&t) or_return
                    side:=t.adds[theirs?len(t.adds)-1:0]
                    if side.address=={} {return {},.Corrupt}
                    e.kind,e.address,e.size,e.conflicts=side.kind,side.address,side.size,0
                }
                append(&entries,e)
            }
            module=nx_folder_put(s,entries[:],name) or_return
        }
        append(&modules,module)
    }
    made:=nx_folder_put(s,modules[:],"") or_return
    return made.address,.None
}

// code with each declaration that held holds in conflict as held has it: how it
// was settled goes with what left it so.
@(private)
code_hold :: proc(s:^store.Store,code,held:store.Hash) -> (left:store.Hash,error:Error) {
    if code=={} || code==held || code_conflicts_count(s,held)==0 {return code,.None}
    root,was:=nx_module(s,code,false) or_return,nx_module(s,held,false) or_return
    for name,slot in was {
        if slot.entry.conflicts==0 {continue}
        now,kept:=root[name]
        if !kept {
            root[name]=slot
            continue
        }
        m,before:=nx_module(s,now.entry.address) or_return,nx_module(s,slot.entry.address) or_return
        for part,x in before {
            if x.entry.kind!=.Conflict {continue}
            def:=part[:min(len(part),32)]
            for half in ([2]string{def,nx_shown(def)}) {m[half]=before[half]}
        }
        entries:=make([dynamic]Tree_Entry,context.temp_allocator)
        for _,x in m {nx_slot_put(s,x,&entries) or_return}
        root[name]={entry=nx_folder_put(s,entries[:],name) or_return}
    }
    modules:=make([dynamic]Tree_Entry,context.temp_allocator)
    for _,x in root {append(&modules,x.entry)}
    made:=nx_folder_put(s,modules[:],"") or_return
    return made.address,.None
}

// ---- The code of a commit

// What c itself attaches as its code, code_empty for none said; zero: it says nothing of it.
commit_code :: proc(c:^Commit) -> store.Hash {
    for a in c.attachments {
        if a.type==ATTACHED_NEXUS_CODE {return a.object}
    }
    return {}
}

// The code of a commit: what it attaches, else what its parents have, merged
// when it has several. {}: none.
repo_code :: proc(r:^Repo,revision:Revision) -> (code:store.Hash,error:Error) {
    if revision=={} {return}
    g:=&r.graph
    graph_extend(g,r.s,{revision}) or_return
    at:=g.lookup[revision]
    if g.apart[at] {
        parents:=make([dynamic]Revision,context.temp_allocator)
        for p in graph_parents(g,at) {append(&parents,g.revisions[p])}
        joined:=parents_code(r,parents[:]) or_return
        g.codes[at],g.apart[at]=joined,false
    }
    return code_read(g.codes[at]),.None
}

// repo_code of a commit that may be in no store yet.
commit_code_of :: proc(r:^Repo,c:^Commit) -> (code:store.Hash,error:Error) {
    if said:=commit_code(c);said!={} {return code_read(said),.None}
    return parents_code(r,c.parents)
}

// The code of parents merged, as parents_tree merges their trees.
parents_code :: proc(r:^Repo,parents:[]Revision) -> (code:store.Hash,error:Error) {
    if len(parents)==0 {return}
    code=repo_code(r,parents[0]) or_return
    bases:=make([dynamic]Revision,context.temp_allocator)
    for p,k in parents[1:] {
        theirs:=repo_code(r,p) or_return
        if theirs==code {continue}
        graph_merge_bases(&r.graph,parents[k],p,&bases) or_return
        base:store.Hash
        if len(bases)>0 {base=repo_code(r,bases[0]) or_return}
        code=code_merge3(r.s,base,code,theirs) or_return
    }
    return
}

// The codes a read of that of revision needs here: its own, or those it merges
// and what they come from, in the temp allocator. None while its history is not here.
codes_read :: proc(g:^Graph_Index,s:^store.Store,revision:Revision) -> []store.Hash {
    out:=make([dynamic]store.Hash,context.temp_allocator)
    if revision=={} || graph_extend(g,s,{revision})!=.None {return nil}
    seen:=make(map[u32]struct{},context.temp_allocator)
    stack:=make([dynamic]u32,context.temp_allocator)
    append(&stack,g.lookup[revision])
    bases:=make([dynamic]Revision,context.temp_allocator)
    for len(stack)>0 {
        at:=pop(&stack)
        if at in seen {continue}
        seen[at]={}
        if !g.apart[at] {
            if code:=code_read(g.codes[at]);code!={} && !slice.contains(out[:],code) {append(&out,code)}
            continue
        }
        parents:=graph_parents(g,at)
        append(&stack,..parents)
        for k in 1..<len(parents) {
            if graph_merge_bases(g,g.revisions[parents[k-1]],g.revisions[parents[k]],&bases)==.None && len(bases)>0 {append(&stack,g.lookup[bases[0]])}
        }
    }
    return out[:]
}

// Gives c the code, over whatever it attached: said when it is not that of
// parents, c's, or is some, and left out when neither has any.
commit_code_set :: proc(r:^Repo,c:^Commit,code:store.Hash) -> Error {
    said:=code
    if said=={} && (parents_code(r,c.parents) or_return)!={} {said=code_empty()}
    if said==commit_code(c) {return .None}
    list,le:=slice.clone_to_dynamic(c.attachments,context.temp_allocator)
    if le!=nil {return .Out_Of_Memory}
    #reverse for a,i in list {if a.type==ATTACHED_NEXUS_CODE {ordered_remove(&list,i)}}
    if said!={} {attachment_add(&list,{ATTACHED_NEXUS_CODE,said}) or_return}
    c.attachments=list[:]
    return .None
}

// How many files and declarations of c are in conflict. Those of a code whose
// records are on the server alone, as those of an old commit, do not count.
commit_conflicts :: proc(r:^Repo,c:^Commit) -> (conflicts:u32,error:Error) {
    totals:=tree_totals(r.s,c.tree) or_return
    held:=make([dynamic]Code_Conflict,context.temp_allocator)
    code,e:=commit_code_of(r,c)
    if e==.None {e=code_conflicts(r.s,code,&held)}
    if e!=.None && e!=.Missing {return 0,e}
    return totals.conflicts+u32(len(held)),.None
}

// Whether c has another code than its parents. One whose parents' is not told
// here, as of an old merge, has: it says one of its own.
commit_code_changed :: proc(r:^Repo,c:^Commit) -> (changed:bool,error:Error) {
    if commit_code(c)=={} {return false,.None}
    before,code,_:=commit_codes(r,c) or_return
    return before!=code,.None
}

// The code of c and that of its parents merged. here false: not all it takes to
// tell them is on this machine, and before is that of the first of its parents.
commit_codes :: proc(r:^Repo,c:^Commit) -> (before,code:store.Hash,here:bool,error:Error) {
    e:Error
    if code,e=commit_code_of(r,c);e==.None {before,e=parents_code(r,c.parents)}
    if e!=.Missing {return before,code,true,e}
    if len(c.parents)>0 {before,_=repo_code(r,c.parents[0])}
    return before,code,false,.None
}
