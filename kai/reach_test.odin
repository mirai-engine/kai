package kai

import "core:slice"
import "core:strings"
import "core:testing"
import "kai:std/base"
import "kai:store"

// The record at address written again as a later version of Kai would: the same
// bytes, under a version this one does not know.
@(private="file")
later_version :: proc(t:^testing.T,s:^store.Store,address:store.Hash) -> store.Hash {
    o,e:=store.object_open(s,address)
    if !testing.expect_value(t,e,store.Error.None) {return {}}
    defer store.object_close(&o)
    meta:=slice.clone(store.object_meta(&o),context.temp_allocator)
    (^Meta)(raw_data(meta)).version+=1
    bytes:=make([]u8,int(store.object_size(&o)),context.temp_allocator)
    testing.expect_value(t,store.object_read(&o,0,bytes),store.Error.None)
    p,_:=store.put_begin(s)
    testing.expect_value(t,store.put_write(&p,bytes),store.Error.None)
    made,_,fe:=store.put_finish(&p,meta)
    testing.expect_value(t,fe,store.Error.None)
    return made
}

// A record this version does not read hides what it names, wherever it is met:
// what a sweep would keep is not known then, and it is told so.
@(test)
a_later_record_anywhere_in_a_history_stops_the_sweep :: proc(t:^testing.T) {
    Where :: enum {None,Commit,Tree,Folder,Conflict,Attachment,Told,Operation,View}
    for at in Where {
        folder:=base.test_folder(t,"kai-later")
        if folder=="" {return}
        s,se:=store.open(strings.concatenate({folder,"/store"},context.temp_allocator))
        if !testing.expect_value(t,se,store.Error.None) {return}
        defer store.close(&s)
        identity:=identity_make()
        r:Repo
        if !testing.expect_value(t,repo_create(&r,&s,identity,random_id(Workspace_Id)),Error.None) {return}
        defer repo_close(&r)

        file,_:=store.put(&s,transmute([]u8)string("a file"))
        inner,_:=folder_put(&s,{{name="a.txt",kind=.File,address=file,size=6,files=1,id={0=1}}})
        terms:=terms_make(Term,context.temp_allocator)
        append(&terms.adds,Term{address=file,size=6,kind=.File},Term{address=empty_address(),kind=.File})
        append(&terms.removes,Term{kind=.File})
        conflict,ce:=conflict_put(&s,&terms)
        testing.expect_value(t,ce,Error.None)
        attached:=inner.address
        #partial switch at {
        case .Folder: inner.address=later_version(t,&s,inner.address)
        case .Conflict: conflict.address=later_version(t,&s,conflict.address)
        case .Attachment: attached=later_version(t,&s,attached)
        }
        inner.name,conflict.name,conflict.id="inner","torn",{0=2}
        root,fe:=folder_put(&s,{inner,conflict})
        testing.expect_value(t,fe,Error.None)
        if at==.Tree {root.address=later_version(t,&s,root.address)}
        c:=Commit{id=random_id(Commit_Id),tree=root.address,author=identity.key,created=1,written=1,attachments={{7,attached}},description="work"}
        revision,pe:=commit_put(&s,&c,&identity)
        testing.expect_value(t,pe,Error.None)
        if at==.Commit {revision=later_version(t,&s,revision)}
        testing.expect_value(t,told_set(&s,"refs-test",{revision},{1}),Error.None)
        if at==.Told {
            address,_:=store.ref_get(&s,SERVER_NAMESPACE,"refs-test")
            testing.expect_value(t,store.ref_set(&s,SERVER_NAMESPACE,"refs-test",later_version(t,&s,address)),store.Error.None)
        }
        o,oe:=op_get(&s,r.op,context.temp_allocator)
        testing.expect_value(t,oe,Error.None)
        head:=r.op
        #partial switch at {
        case .Operation: head=later_version(t,&s,r.op)
        case .View:
            o.view=later_version(t,&s,o.view)
            bytes,ee:=op_encode(&o,context.temp_allocator)
            testing.expect_value(t,ee,Error.None)
            head,_=object_put(&s,.Operation,bytes)
        }
        testing.expect_value(t,store.ref_set(&s,r.namespace,r.ref,head),store.Error.None)
        testing.expect_value(t,store.commit(&s),store.Error.None)

        live:=make([dynamic]store.Hash,context.temp_allocator)
        testing.expectf(t,store_live(&s,&live)==(at==.None?Error.None:.Corrupt),"%v",at)
        if at==.None {testing.expect(t,slice.contains(live[:],file) && slice.contains(live[:],revision))}
    }
}

// Bytes that are no object of the store, where a file is named: nothing hangs
// from them, so a damaged file or result of a cache stops no sweep, and any
// other ref to them does.
@(test)
a_damaged_file_does_not_stop_the_sweep :: proc(t:^testing.T) {
    folder:=base.test_folder(t,"kai-damaged")
    if folder=="" {return}
    s,se:=store.open(strings.concatenate({folder,"/store"},context.temp_allocator))
    if !testing.expect_value(t,se,store.Error.None) {return}
    defer store.close(&s)
    identity:=identity_make()
    // The one chunk of a small file is here, and is no node.
    file,_:=store.put(&s,transmute([]u8)string("a file"))
    chunks:=make([dynamic]store.Hash,context.temp_allocator)
    testing.expect_value(t,object_chunks(&s,file,scratch_make(),nil,&chunks),Error.None)
    damaged:=chunks[0]
    testing.expect_value(t,object_reads(&s,damaged),Error.Corrupt)
    root,_:=folder_put(&s,{{name="a.txt",kind=.File,address=damaged,size=6,files=1,id={0=1}}})
    c:=Commit{id=random_id(Commit_Id),tree=root.address,author=identity.key,created=1,written=1,description="work"}
    revision,pe:=commit_put(&s,&c,&identity)
    testing.expect_value(t,pe,Error.None)
    testing.expect_value(t,store.ref_set(&s,"kai-test","main",revision),store.Error.None)
    testing.expect_value(t,store.ref_set(&s,store.CACHE_PREFIX+"test","built",damaged),store.Error.None)
    testing.expect_value(t,store.commit(&s),store.Error.None)
    live:=make([dynamic]store.Hash,context.temp_allocator)
    testing.expect_value(t,store_live(&s,&live),Error.None)
    testing.expect(t,slice.contains(live[:],revision) && slice.contains(live[:],damaged),"what is here of it stays")
    testing.expect_value(t,store.ref_set(&s,"kai-test","damaged",damaged),store.Error.None)
    testing.expect_value(t,store_live(&s,&live),Error.Corrupt)
}
