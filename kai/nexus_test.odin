package kai

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import "core:time"
import "kai:std/base"
import "kai:store"

@(private="file")
opened :: proc(t:^testing.T,name:string) -> (s:store.Store,folder:string,ok:bool) {
    folder=base.test_folder(t,name)
    if folder=="" {return}
    e:store.Error
    s,e=store.open(strings.concatenate({folder,"/store"},context.temp_allocator))
    return s,folder,testing.expect_value(t,e,store.Error.None)
}

// A type with fields, whose body and name are a byte each.
@(private="file")
Field :: struct {id:int,does,name:u8}

@(private="file")
type_of :: proc(name:u8,fields:[]Field) -> (pair:Nx_Pair) {
    one :: proc(bytes:..u8) -> []u8 {return slice.clone(bytes,context.temp_allocator)}
    sorted:=slice.clone(fields,context.temp_allocator)
    slice.sort_by(sorted,proc(a,b:Field) -> bool {return a.id<b.id})
    does,shows:=make([dynamic]Nx_Part,context.temp_allocator),make([dynamic]Nx_Part,context.temp_allocator)
    append(&does,Nx_Part{NX_TREE,0,one(0,9)})
    append(&shows,Nx_Part{NX_NAME,0,one(name)},Nx_Part{NX_PLACE,0,one(1)})
    for f in sorted {
        append(&does,Nx_Part{NX_TREE,f.id,one(0,f.does)})
        append(&shows,Nx_Part{19,f.id,one(f.name)})
    }
    order:=make([dynamic]u32le,context.temp_allocator)
    for f in fields {append(&order,u32le(f.id))}
    append(&does,Nx_Part{NX_ORDER,0,slice.to_bytes(order[:])})
    pair.record,_=nx_record(.Type,does[:])
    pair.present,_=nx_record(.Present,shows[:])
    return
}

// The cases of os/kai/test/code.test.nx of Nexus: what one client merges the other does alike.
@(test)
two_changes_of_a_type_merge_part_by_part :: proc(t:^testing.T) {
    base:=type_of('A',{{300,1,'a'},{7,2,'b'}})
    // One renames the type and a field and adds one at the end. The other changes the body of that
    // field, takes the second away and adds one in its place.
    ours:=type_of('B',{{300,1,'c'},{7,2,'b'},{20,5,'d'}})
    theirs:=type_of('A',{{300,9,'a'},{40,6,'e'}})
    wanted:=type_of('B',{{300,9,'c'},{40,6,'e'},{20,5,'d'}})
    got,merged,e:=nx_merge(base,ours,theirs)
    testing.expect(t,merged && e==.None && slice.equal(got.record,wanted.record) && slice.equal(got.present,wanted.present))
    one:=type_of('A',{{7,2,'b'}})
    for c in ([]struct{ours,theirs:Nx_Pair,merged:bool}{
        {type_of('A',{{7,3,'b'}}),type_of('A',{{7,4,'b'}}),false},
        {type_of('B',{}),type_of('C',{{7,2,'b'}}),false},
        {type_of('A',{}),type_of('A',{{7,4,'b'}}),false}, // one takes it away, the other changes it
        {type_of('F',{}),type_of('F',{}),true},
    }) {
        _,both,me:=nx_merge(one,c.ours,c.theirs)
        testing.expect(t,both==c.merged && me==.None)
    }
}

@(test)
a_damaged_record_of_nexus_is_corrupt :: proc(t:^testing.T) {
    pair:=type_of('A',{{300,1,'a'},{7,2,'b'}})
    parts,e:=nx_parts(pair.record)
    testing.expect(t,e==.None && len(parts)==4 && parts[2].id==300)
    for n in 0..<len(pair.record) {
        _,cut:=nx_parts(pair.record[:n])
        testing.expect_value(t,cut,Error.Corrupt)
    }
    bytes:=slice.clone(pair.record,context.temp_allocator)
    for &b in bytes {
        b~=255
        _,bad:=nx_parts(bytes)
        testing.expect(t,bad==.None || bad==.Corrupt)
        b~=255
    }
    ids:=[][16]u8{{15=1},{15=2}}
    a,b:=nx_sample_pair({id=1,name="tax",does=1}),nx_sample_pair({id=2,name="total",does=1})
    group:=nx_sample_group(ids,{a,b})
    pairs,ge:=nx_ungroup(group)
    if !testing.expect(t,ge==.None && len(pairs)==2) {return}
    testing.expect(t,slice.equal(pairs[1].record,b.record) && slice.equal(pairs[0].present,a.present) && pairs[1].id==ids[1])
    testing.expect(t,len(group)<len(a.record)+len(a.present)+len(b.record)+len(b.present),"the second pair is copies of the first")
    _,ge=nx_ungroup(nx_sample_group({ids[1],ids[0]},{b,a}))
    testing.expect_value(t,ge,Error.Corrupt)
    for &x in group {
        x~=1
        _,ge=nx_ungroup(group)
        testing.expect(t,ge==.None || ge==.Corrupt || ge==.Out_Of_Memory)
        x~=1
    }
}

// The address of a record a group holds is the one it has on its own, and the
// folder of nothing is known without a store.
@(test)
a_grouped_record_has_the_address_of_its_own :: proc(t:^testing.T) {
    s,_,ok:=opened(t,"kai-nexus-address")
    if !ok {return}
    defer store.close(&s)
    big:=make([]u8,100_000,context.temp_allocator)
    for &b,i in big {b=u8(i*i>>7)}
    large,_:=nx_record(.Decl,{{NX_TREE,0,big}})
    for bytes in ([][]u8{nx_sample_pair({id=1,name="tax"}).record,large}) {
        alone,_:=nx_put(nil,bytes,"x")
        put,e:=nx_put(&s,bytes,"x")
        testing.expect(t,e==.None && alone==put)
        back,be:=nx_get(&s,put.address)
        testing.expect(t,be==.None && slice.equal(back,bytes))
    }
    empty,_:=tree_empty(&s)
    testing.expect_value(t,code_empty(),empty)
}

@(test)
code_merges_by_declaration :: proc(t:^testing.T) {
    s,_,ok:=opened(t,"kai-nexus-merge")
    if !ok {return}
    defer store.close(&s)
    tax,total,item,save:=Nx_Sample{id=1,name="tax",does=1},Nx_Sample{id=2,name="total",does=1},Nx_Sample{id=3,name="Item",does=1},Nx_Sample{id=4,name="save",does=1,owner=3}
    other:=Nx_Sample_Module{name="net",defs={{id=9,name="ping",does=1}}}
    with :: proc(x:Nx_Sample,does:u8,says:=u8(0)) -> Nx_Sample {
        x:=x
        x.does,x.says=does,says
        return x
    }
    for grouped in ([3][3]bool{{false,false,false},{true,true,true},{true,false,true}}) {
        shop :: proc(defs:[]Nx_Sample,grouped:bool,files:="") -> Nx_Sample_Module {return {name="shop",defs=defs,grouped=grouped,files=files}}
        base:=nx_sample_code(t,&s,{shop({tax,total,item,save},grouped[0]),other})
        ours:=nx_sample_code(t,&s,{shop({with(tax,2),total,item,save},grouped[1]),other})
        theirs:=nx_sample_code(t,&s,{shop({tax,with(total,3),item,save},grouped[2]),{name="net",defs={{id=9,name="ping",does=7}}}})
        code,e:=code_merge3(&s,base,ours,theirs)
        testing.expect_value(t,e,Error.None)
        testing.expect_value(t,nx_sample_diff(&s,base,code),"M net.ping, M shop.tax, M shop.total")
        testing.expect_value(t,nx_sample_diff(&s,ours,code),"M net.ping, M shop.total")
        testing.expect_value(t,code_conflicts_count(&s,code),0)
        again,_:=code_merge3(&s,base,theirs,ours)
        testing.expect(t,again==code,"the merge of two sides that do not conflict is one, whichever is ours")
        // What it holds of a declaration is what the side that changed it wrote.
        m,_:=nx_module(&s,code,false)
        defs,_:=nx_module(&s,m["m-shop"].entry.address)
        want,_:=nx_put(nil,nx_sample_pair(with(tax,2)).record,nx_sample_id(1))
        testing.expect(t,defs[nx_sample_id(1)].entry==want && NX_GROUP not_in defs,"each has the address of its own")
        // One comes and one goes on each side, and a comment is no change of what it does.
        ours=nx_sample_code(t,&s,{shop({with(tax,1,5),total,item,save,{id=7,name="fee",does=1}},grouped[1]),other})
        theirs=nx_sample_code(t,&s,{shop({tax,item,save,{id=8,name="tip",does=1}},grouped[2])})
        code,e=code_merge3(&s,base,ours,theirs)
        testing.expect(t,e==.None)
        testing.expect_value(t,nx_sample_diff(&s,base,code),"D net, A shop.fee, P shop.tax, A shop.tip, D shop.total")
    }
}

@(test)
one_declaration_both_change_is_a_conflict_in_it :: proc(t:^testing.T) {
    s,_,ok:=opened(t,"kai-nexus-conflict")
    if !ok {return}
    defer store.close(&s)
    code_of :: proc(t:^testing.T,s:^store.Store,does:[3]u8,grouped:=true) -> store.Hash {
        return nx_sample_code(t,s,{{name="shop",grouped=grouped,defs={{id=1,name="tax",does=does[0]},{id=3,name="Item",does=does[1]},{id=4,name="save",does=does[2],owner=3}}}})
    }
    held :: proc(s:^store.Store,code:store.Hash) -> []Code_Conflict {
        out:=make([dynamic]Code_Conflict,context.temp_allocator)
        code_conflicts(s,code,&out)
        return out[:]
    }
    base,ours,theirs:=code_of(t,&s,{1,1,1}),code_of(t,&s,{2,1,5}),code_of(t,&s,{1,4,6})
    code,e:=code_merge3(&s,base,ours,theirs)
    testing.expect_value(t,e,Error.None)
    list:=held(&s,code)
    if !testing.expectf(t,len(list)==1 && list[0].path=="nx:shop.Item.save" && list[0].id==nx_sample_id(4) && list[0].sides==2,"%v",list) {return}
    testing.expect_value(t,nx_sample_diff(&s,ours,code),"M shop.Item, C shop.Item.save")
    testing.expect_value(t,code_mark(&s,ours,code),'C')
    // Each side whole, by id or all. What did not conflict stays merged.
    for side,i in ([2]store.Hash{code_of(t,&s,{2,4,5},false),code_of(t,&s,{2,4,6},false)}) {
        for ids in ([2][]string{nil,{nx_sample_id(4)}}) {
            settled,re:=code_resolve(&s,code,ids,i==1)
            testing.expectf(t,re==.None && settled==side,"side %d: %s",i,nx_sample_diff(&s,settled,side))
        }
    }
    // A third version joins the two, and one that is a side already does not.
    more,_:=code_merge3(&s,base,code,code_of(t,&s,{1,1,9}))
    testing.expect(t,len(held(&s,more))==1 && held(&s,more)[0].sides==3)
    same,_:=code_merge3(&s,base,code,ours)
    testing.expect(t,len(held(&s,same))==1 && held(&s,same)[0].sides==2)
    // What one side takes away and the other changes stays, and is no conflict.
    gone:=nx_sample_code(t,&s,{{name="shop",grouped=true,defs={{id=3,name="Item",does=1},{id=4,name="save",does=1,owner=3}}}})
    kept,ke:=code_merge3(&s,base,gone,code_of(t,&s,{8,1,1}))
    testing.expect(t,ke==.None && code_conflicts_count(&s,kept)==0)
    testing.expect_value(t,nx_sample_diff(&s,gone,kept),"A shop.tax")
    // Two of one name are told apart.
    twins :: proc(t:^testing.T,s:^store.Store,does:u8) -> store.Hash {return nx_sample_code(t,s,{{name="shop",defs={{id=1,name="f",does=does},{id=2,name="f",does=does}}}})}
    both,_:=code_merge3(&s,twins(t,&s,1),twins(t,&s,2),twins(t,&s,3))
    list=held(&s,both)
    testing.expectf(t,len(list)==2 && list[0].path==fmt.tprintf("nx:shop.f@%s",nx_sample_id(1)) && list[1].path==fmt.tprintf("nx:shop.f@%s",nx_sample_id(2)),"%v",list)
}

// The packs of nxc and the store of Kai hold the same objects: what is written
// there reads back, and a pack cut or changed is none.
@(test)
packs_of_nxc_carry_the_code_both_ways :: proc(t:^testing.T) {
    s,folder,ok:=opened(t,"kai-nexus-packs")
    if !ok {return}
    defer store.close(&s)
    root:=path_join(folder,"work")
    modules:=[]Nx_Sample_Module{{name="shop",grouped=true,defs={{id=1,name="tax",does=1}}},{name="net",defs={{id=2,name="ping",does=1}}}}
    code:=nx_sample_write(t,root,modules)
    testing.expect_value(t,code_import(&s,root,code,{}),Error.None)
    testing.expect_value(t,nx_sample_code(t,&s,modules),code)
    at:=path_join(root,".kai/packs/local/meta")
    listed,_:=base.folder_list(at,context.temp_allocator)
    if !testing.expect_value(t,len(listed),1) {return}
    // Written again, nothing is added; a sibling shares the file itself.
    testing.expect_value(t,code_export(&s,root,code,""),Error.None)
    twin:=path_join(folder,"twin")
    os.make_directory_all(path_join(twin,STATE_FOLDER))
    testing.expect_value(t,code_export(&s,twin,code,root),Error.None)
    path:=path_join(at,listed[0].name)
    a,_:=os.stat(path,context.temp_allocator)
    b,be:=os.stat(path_join(path_join(twin,".kai/packs/local/meta"),listed[0].name),context.temp_allocator)
    testing.expect(t,be==nil && (ODIN_OS==.Windows || a.inode==b.inode),"the pack is linked, not copied")
    bytes,_:=os.read_entire_file(path,context.temp_allocator)
    fresh,_:=store.open(path_join(folder,"fresh"))
    defer store.close(&fresh)
    other:=path_join(folder,"bad")
    os.make_directory_all(path_join(other,".kai/packs/local/meta"))
    for n in ([]int{0,50,len(bytes)-1,len(bytes)}) {
        part:=slice.clone(bytes[:n],context.temp_allocator)
        if n==len(bytes) {part[size_of(Mpak_Head)+size_of(store.Hash)+6]~=1} // a byte of a chunk
        testing.expect(t,os.write_entire_file(path_join(path_join(other,".kai/packs/local/meta"),listed[0].name),part)==nil)
        testing.expect_value(t,code_import(&fresh,other,code,{}),Error.Code_Lost)
    }
}

// A working copy carries the code nxc writes in its folder: each operation puts
// in .kai/nx the code of the commit it stands on.
@(test)
a_workspace_carries_the_code_of_its_commits :: proc(t:^testing.T) {
    s,folder,ok:=opened(t,"kai-nexus-workspace")
    if !ok {return}
    defer store.close(&s)
    root:=path_join(folder,"work")
    os.make_directory_all(root)
    testing.expect(t,os.write_entire_file(path_join(root,"a.txt"),transmute([]u8)string("one\n"))==nil)
    w:Workspace
    if !testing.expect_value(t,workspace_create(&w,root,&s,identity_make()),Error.None) {return}
    defer workspace_close(&w)
    r:=&w.repo
    stands :: proc(t:^testing.T,w:^Workspace,code:store.Hash,says:string,loc:=#caller_location) {
        held,e:=repo_code(&w.repo,repo_working(&w.repo))
        testing.expectf(t,e==.None && held==code,"%s: the commit has the code",says,loc=loc)
        testing.expectf(t,nx_sample_read(w.root)==code,"%s: .kai/nx names it",says,loc=loc)
        if code!={} {testing.expectf(t,nx_sample_whole(t,w.root),"%s: nxc reads it",says,loc=loc)}
    }
    commit :: proc(t:^testing.T,w:^Workspace,text:string,loc:=#caller_location) -> Revision {
        workspace_snapshot(w)
        _,e:=workspace_new(w,{repo_working(&w.repo)},closing=text)
        testing.expect_value(t,e,Error.None,loc=loc)
        c,_:=commit_get(w.repo.s,repo_working(&w.repo),context.temp_allocator)
        return c.parents[0]
    }
    shop :: proc(tax,total:u8) -> []Nx_Sample_Module {
        defs:=slice.clone([]Nx_Sample{{id=1,name="tax",does=tax},{id=2,name="total",does=total}},context.temp_allocator)
        return slice.clone([]Nx_Sample_Module{{name="shop",grouped=true,defs=defs}},context.temp_allocator)
    }
    plain:=commit(t,&w,"text alone")
    stands(t,&w,{},"none")
    one:=nx_sample_write(t,root,shop(1,1))
    st,se:=workspace_status(&w,context.temp_allocator)
    testing.expect(t,se==.None && len(st.changes)==0)
    stands(t,&w,one,"a snapshot")
    c,_:=commit_get(&s,st.revision,context.temp_allocator)
    empty,_:=commit_empty(r,&c)
    testing.expect(t,!empty && commit_code(&c)==one,"code alone is a change")
    first:=commit(t,&w,"the tree")
    stands(t,&w,one,"a commit")
    c,_=commit_get(&s,repo_working(r),context.temp_allocator)
    empty,_=commit_empty(r,&c)
    testing.expect(t,empty && commit_code(&c)==one,"the next one starts with it, unchanged")
    two:=nx_sample_write(t,root,shop(2,1))
    commit(t,&w,"tax")
    stands(t,&w,two,"another commit")
    // Going back to a commit from before the tree takes .kai/nx away.
    _,e:=workspace_new(&w,{plain})
    testing.expect_value(t,e,Error.None)
    stands(t,&w,{},"before the tree")
    testing.expect(t,!os.exists(path_join(root,NX_FILE)) && !os.exists(path_join(root,NX_BASE_FILE)))
    _,e=workspace_new(&w,{first})
    testing.expect_value(t,e,Error.None)
    stands(t,&w,one,"back to the first")
    // An undo and a redo move it, and keep what nxc wrote since.
    undo :: proc(t:^testing.T,w:^Workspace,redo:=false,loc:=#caller_location) {
        workspace_snapshot(w)
        target:=redo?op_redo_target:op_undo_target
        op,e:=target(&w.repo)
        testing.expect_value(t,e,Error.None,loc=loc)
        testing.expect_value(t,op_undo(&w.repo,op),Error.None,loc=loc)
        testing.expect_value(t,workspace_update(w),Error.None,loc=loc)
    }
    undo(t,&w)
    stands(t,&w,{},"undone")
    undo(t,&w,true)
    stands(t,&w,one,"redone")
    nx_sample_write(t,root,shop(1,7))
    undo(t,&w)
    undo(t,&w,true)
    held,_:=repo_code(r,repo_working(r))
    testing.expect_value(t,nx_sample_diff(&s,one,held),"M shop.total")
    // A restore gives the code of a commit, alone when .kai/nx is what it names.
    _,e=commit_restore(r,repo_working(r),first)
    testing.expect(t,e==.None && workspace_update(&w)==.None)
    stands(t,&w,one,"restored")
    _,e=commit_restore(r,repo_working(r),plain,{CODE_PATH})
    testing.expect(t,e==.None && workspace_update(&w)==.None)
    stands(t,&w,{},"restored to none")
    c,_=commit_get(&s,repo_working(r),context.temp_allocator)
    testing.expect(t,commit_code(&c)==code_empty(),"none over a parent that has some is said")
    _,e=commit_restore(r,repo_working(r),first,{CODE_PATH})
    testing.expect(t,e==.None && workspace_update(&w)==.None)
    // .kai/nx lost is no change: it is written again. One that names what nobody has stops.
    os.remove(path_join(root,NX_FILE))
    _,e=workspace_snapshot(&w)
    testing.expect_value(t,e,Error.None)
    stands(t,&w,one,"written again")
    code_note(path_join(root,NX_FILE),{0=9})
    _,e=workspace_snapshot(&w)
    testing.expect_value(t,e,Error.Code_Lost)
    os.remove(path_join(root,NX_FILE))
    // nxc writes as it takes the last module away: the folder of nothing.
    digits:[64]u8
    testing.expect(t,os.write_entire_file(path_join(root,NX_FILE),transmute([]u8)store.hex(code_empty(),&digits))==nil)
    _,e=workspace_snapshot(&w)
    testing.expect_value(t,e,Error.None)
    stands(t,&w,{},"taken away")
    undone:=commit(t,&w,"no tree")
    code,_:=repo_code(r,undone)
    testing.expect(t,code=={})
}

// Another folder of the repository starts with the code of its commit, linked
// from the one it came from, and closing it leaves nothing of nxc behind.
@(test)
another_workspace_starts_with_the_code :: proc(t:^testing.T) {
    s,folder,ok:=opened(t,"kai-nexus-sibling")
    if !ok {return}
    defer store.close(&s)
    root,twin:=path_join(folder,"work"),path_join(folder,"twin")
    os.make_directory_all(root)
    identity:=identity_make()
    w,x:Workspace
    if !testing.expect_value(t,workspace_create(&w,root,&s,identity),Error.None) {return}
    defer workspace_close(&w)
    code:=nx_sample_write(t,root,{{name="shop",grouped=true,defs={{id=1,name="tax",does=1}}}})
    workspace_snapshot(&w)
    _,e:=workspace_new(&w,{repo_working(&w.repo)},closing="the tree")
    testing.expect_value(t,e,Error.None)
    if !testing.expect_value(t,workspace_add(&x,twin,&s,root,identity),Error.None) {return}
    testing.expectf(t,nx_sample_read(twin)==code,"the folder names the code: %q",x.waiting)
    testing.expect(t,nx_sample_whole(t,twin))
    edited:=nx_sample_write(t,twin,{{name="shop",grouped=true,defs={{id=1,name="tax",does=2}}}})
    pending,pe:=workspace_pending(&s,twin,nil)
    testing.expectf(t,pe==.None && pending==CODE_PATH,"%v %v",pending,pe)
    kept,_,fe:=workspace_forget(&x)
    testing.expect(t,fe==.None && kept!={} && !os.exists(twin),"the folder goes whole")
    repo_refresh(&w.repo)
    held,_:=repo_code(&w.repo,kept)
    testing.expect(t,held==edited,"and its code stays in the commit")
}

// A commit that says nothing of its code has that of its parents, merged when
// it has two, and one that is rewritten under another takes its code.
@(test)
a_commit_that_says_nothing_has_the_code_of_its_parents :: proc(t:^testing.T) {
    s,folder,ok:=opened(t,"kai-nexus-inherit")
    if !ok {return}
    defer store.close(&s)
    root:=path_join(folder,"work")
    os.make_directory_all(root)
    w:Workspace
    if !testing.expect_value(t,workspace_create(&w,root,&s,identity_make()),Error.None) {return}
    defer workspace_close(&w)
    r:=&w.repo
    code_of :: proc(t:^testing.T,s:^store.Store,tax,total:u8) -> store.Hash {
        return nx_sample_code(t,s,{{name="shop",grouped=true,defs={{id=1,name="tax",does=tax},{id=2,name="total",does=total}}}})
    }
    tree,_:=tree_empty(&s)
    put :: proc(t:^testing.T,r:^Repo,tree,code:store.Hash,parents:..Revision) -> Revision {
        c:=Commit{id=random_id(Commit_Id),tree=tree,author=r.identity.key,created=1,written=time.now()._nsec,parents=parents}
        if code!={} {c.attachments={{ATTACHED_NEXUS_CODE,code}}}
        revision,e:=commit_put(r.s,&c,&r.identity)
        testing.expect_value(t,e,Error.None)
        return revision
    }
    base:=put(t,r,tree,code_of(t,&s,1,1))
    silent:=put(t,r,tree,{},put(t,r,tree,{},base))
    ours,theirs:=put(t,r,tree,code_of(t,&s,2,1),silent),put(t,r,tree,code_of(t,&s,1,3),silent)
    merge:=put(t,r,tree,{},ours,theirs)
    on:=put(t,r,tree,{},merge)
    g:Graph_Index
    graph_init(&g,context.temp_allocator)
    testing.expect_value(t,len(codes_read(&g,&s,on)),3) // both sides and what they come from
    for x in ([]struct{at:Revision,tax,total:u8}{{silent,1,1},{ours,2,1},{on,2,3},{merge,2,3}}) {
        got,e:=repo_code(r,x.at)
        testing.expectf(t,e==.None && nx_sample_diff(&s,code_of(t,&s,x.tax,x.total),got)=="","%v",x)
    }
    gone:=put(t,r,tree,code_empty(),on)
    none,_:=repo_code(r,put(t,r,tree,{},gone))
    testing.expect(t,none=={})
}
