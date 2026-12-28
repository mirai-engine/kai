package client

import "core:slice"
import "core:testing"
import "core:time"
import vcs "kai:kai"
import "kai:store"

// A store a later version of Kai wrote in too is not swept by this one: what
// its records name is not known, and all of it stays.
@(test)
a_clean_drops_nothing_of_a_store_a_later_version_wrote_in :: proc(t:^testing.T) {
    x:Solo
    if !solo_open(t,&x,"kai-clean-later") {return}
    defer solo_close(&x)
    // A commit of a later version, the one name of a file.
    file,fe:=store.put(&x.s,transmute([]u8)string("what only the later record names"))
    testing.expect_value(t,fe,store.Error.None)
    meta:=vcs.object_meta(.Commit)
    (^vcs.Meta)(&meta).version+=1
    p,_:=store.put_begin(&x.s)
    testing.expect_value(t,store.put_write(&p,slice.clone(file[:],context.temp_allocator)),store.Error.None)
    later,_,pe:=store.put_finish(&p,meta[:])
    testing.expect_value(t,pe,store.Error.None)
    testing.expect_value(t,store.ref_set(&x.s,"kai-test","later",later),store.Error.None)
    testing.expect_value(t,store.commit(&x.s),store.Error.None)

    // Past the grace of a chunk just written, when a sweep takes what nothing names.
    now:=time.now()._nsec+i64(2*store.GRACE)
    at,oe:=store.ref_get(&x.s,x.p.workspace.repo.namespace,x.p.workspace.repo.ref)
    testing.expect_value(t,oe,store.Error.None)
    _,e:=clean(&x.s,&x.m,now)
    testing.expect_value(t,e,vcs.Error.Corrupt)
    _,e=sweep(&x.s)
    testing.expect_value(t,e,vcs.Error.Corrupt)
    _,e=prune(&x.s,now)
    testing.expect_value(t,e,vcs.Error.Corrupt)
    for address in ([]store.Hash{file,later}) {testing.expect(t,vcs.object_whole(&x.s,address,vcs.scratch_make()),"all of it stays")}
    still,_:=store.ref_get(&x.s,x.p.workspace.repo.namespace,x.p.workspace.repo.ref)
    testing.expect(t,still==at,"nor is the operation log pruned")

    // The same store, once nothing it does not read is named.
    testing.expect_value(t,store.ref_remove(&x.s,"kai-test","later"),store.Error.None)
    testing.expect_value(t,store.commit(&x.s),store.Error.None)
    live:=make([dynamic]store.Hash,context.temp_allocator)
    testing.expect_value(t,vcs.store_live(&x.s,&live),vcs.Error.None)
    _,se:=store.machine_sweep(&x.s,live[:],now=time.unix(0,now),reclaim=true)
    testing.expect_value(t,se,store.Error.None)
    testing.expect(t,!vcs.object_whole(&x.s,file,vcs.scratch_make()),"then what nothing names goes")
}
