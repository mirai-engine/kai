package kai

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "kai:store"

// Code of Nexus Lang as nxc writes it, for the tests: records made by hand with
// the shape docs/ast-binario.md of Nexus gives them. Those of nxc itself are in
// tools/nexus_cross.sh.

// A declaration: the last byte of its DefId, its name, a byte for what it does
// and another for the comments in it. owner: that of its type.
Nx_Sample :: struct {
    id:u8,
    name:string,
    does:u8,
    owner:u8,
    says:u8,
}

Nx_Sample_Module :: struct {
    name:string,
    defs:[]Nx_Sample,
    grouped:bool, // in one record, d, as nxc keeps what it imports
    files:string, // of the module
}

nx_sample_id :: proc(id:u8) -> string {return fmt.tprintf("%032x",id)}

nx_sample_pair :: proc(x:Nx_Sample) -> (pair:Nx_Pair) {
    owner:[16]u8
    owner[15]=x.owner
    // A tree that names nothing and has one node, filled up so that two are alike.
    tree:=make([]u8,60,context.temp_allocator)
    tree[1]=x.does
    does:=make([dynamic]Nx_Part,context.temp_allocator)
    if x.owner!=0 {append(&does,Nx_Part{NX_OWNER,0,nx_sample_bytes(owner[:])})}
    append(&does,Nx_Part{NX_TREE,0,tree})
    shows:=[]Nx_Part{{NX_NAME,0,transmute([]u8)x.name},{NX_PLACE,0,nx_sample_bytes({x.id})},{NX_LAYOUT,0,nx_sample_bytes({x.says})}}
    pair.record,_=nx_record(.Decl,does[:])
    pair.present,_=nx_record(.Present,shows)
    return
}

@(private="file")
nx_sample_bytes :: proc(bytes:[]u8) -> []u8 {
    out:=make([]u8,len(bytes),context.temp_allocator)
    copy(out,bytes)
    return out
}

// The record d of pairs in order of DefId, packed as os/kai/folio packs it.
nx_sample_group :: proc(ids:[][16]u8,pairs:[]Nx_Pair) -> []u8 {
    plain:=writer_make(context.temp_allocator)
    for pair,i in pairs {
        write_value(&plain,ids[i])
        for bytes in ([2][]u8{pair.record,pair.present}) {
            number_write(&plain,len(bytes))
            write_bytes(&plain,bytes)
        }
    }
    b:=plain.data[:]
    w:=writer_make(context.temp_allocator)
    write_value(&w,u32le(len(b)))
    first,at:=0,0
    search: for at+4<=len(b) {
        for old in max(0,at-65535)..<at {
            if string(b[old:][:4])!=string(b[at:][:4]) {continue}
            n:=4
            for n<2048 && at+n<len(b) && b[at+n]==b[old+n] {n+=1}
            number_write(&w,at-first)
            write_bytes(&w,b[first:at])
            write_value(&w,u16le(at-old))
            number_write(&w,n-4)
            at+=n
            first=at
            continue search
        }
        at+=1
    }
    number_write(&w,len(b)-first)
    write_bytes(&w,b[first:])
    record,_:=nx_record(.Module,{{NX_GROUP_TAG,0,w.data[:]}})
    return record
}

// Puts modules in s: the root of their code.
nx_sample_code :: proc(t:^testing.T,s:^store.Store,modules:[]Nx_Sample_Module,loc:=#caller_location) -> store.Hash {
    roots:=make([dynamic]Tree_Entry,context.temp_allocator)
    for m in modules {
        entries:=make([dynamic]Tree_Entry,context.temp_allocator)
        head,he:=nx_record(.Module,{{32,0,transmute([]u8)m.name},{33,1,transmute([]u8)m.files}})
        put :: proc(t:^testing.T,s:^store.Store,out:^[dynamic]Tree_Entry,bytes:[]u8,name:string) {
            e,pe:=nx_put(s,bytes,name)
            testing.expect_value(t,pe,Error.None)
            append(out,e)
        }
        testing.expect_value(t,he,Error.None,loc=loc)
        put(t,s,&entries,head,NX_HEAD)
        ids,pairs:=make([dynamic][16]u8,context.temp_allocator),make([dynamic]Nx_Pair,context.temp_allocator)
        for d in m.defs {
            pair:=nx_sample_pair(d)
            append(&ids,[16]u8{15=d.id})
            append(&pairs,pair)
            if m.grouped {continue}
            put(t,s,&entries,pair.record,nx_sample_id(d.id))
            put(t,s,&entries,pair.present,nx_shown(nx_sample_id(d.id)))
        }
        if m.grouped {put(t,s,&entries,nx_sample_group(ids[:],pairs[:]),NX_GROUP)}
        folder,fe:=nx_folder_put(s,entries[:],strings.concatenate({NX_MODULE,m.name},context.temp_allocator))
        testing.expect_value(t,fe,Error.None,loc=loc)
        append(&roots,folder)
    }
    root,e:=nx_folder_put(s,roots[:],"")
    testing.expect_value(t,e,Error.None,loc=loc)
    return root.address
}

// Writes modules in the folder of a workspace as nxc does, in its packs and then
// .kai/nx, through a store of its own: that of the workspace knows nothing of it.
nx_sample_write :: proc(t:^testing.T,root:string,modules:[]Nx_Sample_Module,loc:=#caller_location) -> store.Hash {
    path:=fmt.tprintf("%s-nxc",root)
    s,e:=store.open(path)
    if !testing.expect_value(t,e,store.Error.None,loc=loc) {return {}}
    defer store.close(&s)
    code:=nx_sample_code(t,&s,modules,loc)
    testing.expect_value(t,code_export(&s,root,code,""),Error.None,loc=loc)
    testing.expect_value(t,code_note(path_join(root,NX_FILE),code),Error.None,loc=loc)
    return code
}

// What .kai/nx names, {} when it is not there.
nx_sample_read :: proc(root:string) -> store.Hash {
    code,_,_:=code_file(path_join(root,NX_FILE))
    return code
}

// Whether nxc could read there all of the code .kai/nx names: every chunk of it is in the packs.
nx_sample_whole :: proc(t:^testing.T,root:string,loc:=#caller_location) -> bool {
    path:=fmt.tprintf("%s-read",root)
    os.remove_all(path)
    s,e:=store.open(path)
    if !testing.expect_value(t,e,store.Error.None,loc=loc) {return false}
    defer store.close(&s)
    return testing.expect_value(t,code_import(&s,root,nx_sample_read(root),{}),Error.None,loc=loc)
}

// The changes from a to b as lines: a mark, the module and the name.
nx_sample_diff :: proc(s:^store.Store,a,b:store.Hash) -> string {
    rows:=make([dynamic]Code_Change,context.temp_allocator)
    if e:=code_diff(s,a,b,&rows);e!=.None {return fmt.tprint(e)}
    lines:=make([dynamic]string,context.temp_allocator)
    for x in rows {append(&lines,fmt.tprintf("%c %s%s%s",x.mark,x.module,x.name!=""?".":"",x.name))}
    return strings.join(lines[:],", ",context.temp_allocator)
}
