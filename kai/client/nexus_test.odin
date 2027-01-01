package client

import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import vcs "kai:kai"
import "kai:kai/hub"

// The code of a shop of two functions and a type, each with a byte for what it does.
@(private="file")
shop :: proc(tax,total:u8,save:=u8(1)) -> []vcs.Nx_Sample_Module {
    defs:=slice.clone([]vcs.Nx_Sample{{id=1,name="tax",does=tax},{id=2,name="total",does=total},{id=3,name="Item",does=1},{id=4,name="save",does=save,owner=3}},context.temp_allocator)
    return slice.clone([]vcs.Nx_Sample_Module{{name="shop",grouped=true,defs=defs}},context.temp_allocator)
}

// Writes code as nxc does and commits it alone: no file changed.
@(private="file")
code_commit :: proc(t:^testing.T,x:^Solo,modules:[]vcs.Nx_Sample_Module,text:string,loc:=#caller_location) -> vcs.Revision {
    vcs.nx_sample_write(t,x.root,modules,loc)
    return solo_commit(t,x,text,loc)
}

// How the code of the folder differs from modules: "" when it is theirs.
@(private="file")
differs :: proc(t:^testing.T,x:^Solo,root:string,modules:[]vcs.Nx_Sample_Module) -> string {
    return vcs.nx_sample_diff(&x.s,vcs.nx_sample_code(t,&x.s,modules),vcs.nx_sample_read(root))
}

@(test)
branches_carry_the_code_and_merge_it_by_declaration :: proc(t:^testing.T) {
    x:Solo
    if !solo_open(t,&x,"kai-nexus-branches") {return}
    defer solo_close(&x)
    w:=&x.p.workspace
    code_commit(t,&x,shop(1,1),"the tree")
    _,e:=branch_start(&x.p,&x.m,"tax","","",true)
    testing.expect_value(t,e,vcs.Error.None)
    tax:=revision_text(code_commit(t,&x,shop(2,1),"tax"))
    solo_switch(t,&x,"main")
    testing.expect_value(t,differs(t,&x,x.root,shop(1,1)),"")
    code_commit(t,&x,shop(1,3),"total")
    solo_switch(t,&x,"tax")
    testing.expect_value(t,differs(t,&x,x.root,shop(2,1)),"")
    solo_switch(t,&x,"main")
    taken,me:=merge(&x.p,&x.m,"tax",nil)
    testing.expectf(t,me==.None && taken.conflicts==0 && taken.commit!={},"%v %v %s",me,taken,x.m.why)
    testing.expect_value(t,differs(t,&x,x.root,shop(2,3)),"")
    testing.expect(t,vcs.nx_sample_whole(t,x.root),"nxc reads the merge")
    st,_:=status_report(&x.p,nil)
    testing.expect(t,len(st.files)==0 && st.code==nil && st.conflicts==0)
    // One undo takes it back, a redo does it again, and a revert takes one side out of it.
    _,e=undo(w,&x.m,1,"",nil)
    testing.expect(t,e==.None && differs(t,&x,x.root,shop(1,3))=="")
    _,e=redo(w,1,nil)
    testing.expect(t,e==.None && differs(t,&x,x.root,shop(2,3))=="")
    reverted,re:=revert(&x.p,&x.m,tax,nil)
    testing.expectf(t,re==.None && reverted.commit!={},"%v %s",re,x.m.why)
    testing.expect_value(t,differs(t,&x,x.root,shop(1,3)),"")
    again,ae:=revert(&x.p,&x.m,tax,nil)
    testing.expect(t,ae==.None && again.already)
    // What is not committed joins the last commit with --amend, or is dropped.
    vcs.nx_sample_write(t,x.root,shop(1,8))
    amended,ame:=amend(&x.p,&x.m,"")
    testing.expectf(t,ame==.None && amended!={},"%v %s",ame,x.m.why)
    st,_=status_report(&x.p,nil)
    testing.expect(t,len(st.files)==0 && differs(t,&x,x.root,shop(1,8))=="")
    vcs.nx_sample_write(t,x.root,shop(9,8))
    st,_=status_report(&x.p,nil)
    code,changed:=st.code.?
    if testing.expectf(t,changed && len(st.files)==1 && len(code.changes)==1,"%v",st.files) {
        testing.expect(t,st.files[0].path==".kai/nx" && st.files[0].change=="modified" && code.here && len(code.conflicts)==0)
        testing.expect(t,code.changes[0].module=="shop" && code.changes[0].name=="tax" && code.changes[0].change=="modified" && code.changes[0].id==vcs.nx_sample_id(1))
    }
    parent,_:=revision_find(w,"@-")
    testing.expect_value(t,restore(w,parent,nil,nil),vcs.Error.None)
    testing.expect_value(t,differs(t,&x,x.root,shop(1,8)),"")
    // A commit of files alone leaves the code for the next one.
    write(t,x.root,"a.txt","changed\n")
    vcs.nx_sample_write(t,x.root,shop(4,8))
    part,pe:=commit(&x.p,&x.m,"the file",{"a.txt"},nil)
    testing.expectf(t,pe==.None,"%s",x.m.why)
    held,_:=vcs.repo_code(&w.repo,part)
    testing.expect_value(t,vcs.nx_sample_diff(&x.s,vcs.nx_sample_code(t,&x.s,shop(1,8)),held),"")
    solo_commit(t,&x,"the code")
    testing.expect_value(t,differs(t,&x,x.root,shop(4,8)),"")
}

@(test)
a_declaration_two_branches_changed_is_resolved_by_side :: proc(t:^testing.T) {
    for whole in ([2]Resolve_Whole{.Ours,.Theirs}) {
        for path in ([3]string{"nx:shop.Item.save",".kai/nx",""}) {
            x:Solo
            if !solo_open(t,&x,"kai-nexus-resolve") {return}
            defer solo_close(&x)
            w:=&x.p.workspace
            code_commit(t,&x,shop(1,1),"the tree")
            branch_new(&x.p,&x.m,"other")
            code_commit(t,&x,shop(2,1,5),"other")
            solo_switch(t,&x,"main")
            code_commit(t,&x,shop(1,3,6),"mine")
            result,le:=land(&x.p,&x.m,"other")
            testing.expectf(t,le==.Merge_Conflicts && slice.equal(result.conflict_paths,[]string{"nx:shop.Item.save"}),"%v %v",le,result)
            taken,e:=merge(&x.p,&x.m,"other",nil)
            testing.expectf(t,e==.None && taken.conflicts==1 && taken.commit=={},"%v %v %s",e,taken,x.m.why)
            testing.expect(t,strings.contains(taken_text(&x.p,taken),"1 declaration is in conflict"),taken_text(&x.p,taken))
            st,se:=status_report(&x.p,nil)
            code,changed:=st.code.?
            if !testing.expectf(t,se==.None && st.conflicts==1 && changed && len(code.conflicts)==1,"%v %v",se,st.code) {return}
            testing.expect(t,code.conflicts[0].path=="nx:shop.Item.save" && code.conflicts[0].sides==2 && code.conflicts[0].id==vcs.nx_sample_id(4))
            testing.expect_value(t,st.files[0].change,"conflict")
            list:=make([dynamic]Conflict_View,context.temp_allocator)
            why:string
            _,e=resolve(w,x.p.host,{},&list,&why)
            testing.expect(t,e==.None && len(list)==1 && list[0].code && list[0].path=="nx:shop.Item.save")
            clear(&list)
            _,e=resolve(w,x.p.host,{file="nx:shop.tax",whole=.Ours},&list,&why)
            testing.expect(t,e==.Invalid_Argument && strings.contains(why,"not in conflict"),why)
            why=""
            n,re:=resolve(w,x.p.host,{file=path,whole=whole,all=path==""},&list,&why)
            testing.expectf(t,re==.None && n==1 && len(list)==0,"%v %d %s",re,n,why)
            testing.expect_value(t,differs(t,&x,x.root,shop(2,3,whole==.Ours?6:5)),"")
            solo_commit(t,&x,"merged")
            st,_=status_report(&x.p,nil)
            testing.expect(t,st.conflicts==0 && st.code==nil)
            // An undo of the resolve brings the conflict back, and nxc settles it by writing it again.
            for _ in 0..<2 {undo(w,&x.m,1,"",nil)}
            st,_=status_report(&x.p,nil)
            testing.expect_value(t,st.conflicts,1)
            vcs.nx_sample_write(t,x.root,shop(2,3,7))
            solo_commit(t,&x,"written again")
            testing.expect_value(t,differs(t,&x,x.root,shop(2,3,7)),"")
            st,_=status_report(&x.p,nil)
            testing.expect_value(t,st.conflicts,0)
        }
    }
}

@(test)
landing_a_folder_lands_its_code :: proc(t:^testing.T) {
    x:Solo
    if !solo_open(t,&x,"kai-nexus-land") {return}
    defer solo_close(&x)
    code_commit(t,&x,shop(1,1),"the tree")
    opened,e:=branch_start(&x.p,&x.m,"task","","",false)
    if !testing.expectf(t,e==.None,"%v %s",e,x.m.why) {return}
    testing.expect(t,differs(t,&x,opened.path,shop(1,1))=="" && vcs.nx_sample_whole(t,opened.path),"the folder starts with the code")
    other:Project
    if !testing.expect_value(t,project_open(&other,opened.path,&x.s),vcs.Error.None) {return}
    vcs.nx_sample_write(t,opened.path,shop(2,1))
    source,ce:=commit(&other,&x.m,"tax",nil,nil)
    testing.expect_value(t,ce,vcs.Error.None)
    project_close(&other)
    code_commit(t,&x,shop(1,4),"total meanwhile")
    // What nxc wrote there and nobody committed keeps the folder.
    result,le:=land(&x.p,&x.m,"task",{expect_source=revision_text(source)})
    testing.expectf(t,le==.None && result.removed && !result.already && !os.exists(opened.path),"%v %v %s",le,result,x.m.why)
    testing.expect_value(t,differs(t,&x,x.root,shop(2,4)),"")
    tip:=solo_stands(&x,"main")
    c,_:=vcs.commit_get(&x.s,tip,context.temp_allocator)
    testing.expect(t,len(c.parents)==1 && len(c.attachments)==1 && c.attachments[0].type==vcs.ATTACHED_NEXUS_CODE)
    opened,e=branch_start(&x.p,&x.m,"again","","",false)
    testing.expect_value(t,e,vcs.Error.None)
    vcs.nx_sample_write(t,opened.path,shop(2,5))
    result,le=land(&x.p,&x.m,"again")
    testing.expectf(t,le==.None && !result.removed && strings.contains(result.cleanup,".kai/nx"),"%v %v",le,result)
    testing.expect_value(t,vcs.nx_sample_diff(&x.s,vcs.nx_sample_code(t,&x.s,shop(2,5)),vcs.nx_sample_read(opened.path)),"")
}

// Two machines over a server that speaks kai/32: the code and its packs go and
// come with the commits, and what both wrote meanwhile merges by declaration.
@(test)
a_server_carries_the_code_between_two_machines :: proc(t:^testing.T) {
    a,b:Solo
    sv:hub.Server
    if !personal_open(t,&a,&sv,"kai-nexus-server") {return}
    defer hub.server_stop(&sv)
    defer solo_close(&a)
    vcs.nx_sample_write(t,a.root,shop(1,1))
    first,_,e:=push(&a.p,&a.m,{closing="the tree"},nil)
    testing.expectf(t,e==.None,"%v %s",e,a.m.why)
    if !personal_copy(t,&a,&b,"desktop") {return}
    defer solo_close(&b)
    testing.expect(t,differs(t,&b,b.root,shop(1,1))=="" && vcs.nx_sample_whole(t,b.root),"a clone has the code")
    c,ce:=vcs.commit_get(&b.s,first,context.temp_allocator)
    testing.expect(t,ce==.None && len(c.attachments)==1 && c.attachments[0]==(vcs.Attachment{vcs.ATTACHED_NEXUS_CODE,vcs.nx_sample_read(a.root)}))
    // A commit of a file alone keeps the code, as it goes and as it comes.
    write(t,b.root,"a.txt","from b\n")
    _,_,e=push(&b.p,&b.m,{closing="a file"},nil)
    testing.expectf(t,e==.None,"%v %s",e,b.m.why)
    _,pe:=pull(&a.p,&a.m,"",nil)
    testing.expectf(t,pe==.None && differs(t,&a,a.root,shop(1,1))=="","%v %s",pe,a.m.why)
    // Each changes another function of the module.
    vcs.nx_sample_write(t,a.root,shop(2,1))
    _,_,e=push(&a.p,&a.m,{closing="tax"},nil)
    testing.expectf(t,e==.None,"%v %s",e,a.m.why)
    code_commit(t,&b,shop(1,3),"total")
    pulled,be:=pull(&b.p,&b.m,"",nil)
    testing.expectf(t,be==.None && pulled.conflicts==0 && !pulled.up_to_date,"%v %v %s",be,pulled,b.m.why)
    testing.expect_value(t,differs(t,&b,b.root,shop(2,3)),"")
    _,_,e=push(&b.p,&b.m,{},nil)
    testing.expectf(t,e==.None,"%v %s",e,b.m.why)
    _,pe=pull(&a.p,&a.m,"",nil)
    testing.expectf(t,pe==.None && differs(t,&a,a.root,shop(2,3))=="" && vcs.nx_sample_whole(t,a.root),"%v %s",pe,a.m.why)
    // The same function on both: a push waits until it is settled.
    vcs.nx_sample_write(t,a.root,shop(2,3,7))
    _,_,e=push(&a.p,&a.m,{closing="save"},nil)
    testing.expectf(t,e==.None,"%v %s",e,a.m.why)
    code_commit(t,&b,shop(2,3,8),"save too")
    pulled,be=pull(&b.p,&b.m,"",nil)
    testing.expectf(t,be==.None && pulled.conflicts==1,"%v %v %s",be,pulled,b.m.why)
    _,_,e=push(&b.p,&b.m,{},nil)
    testing.expectf(t,e==.Invalid_Argument && strings.contains(b.m.why,"nx:shop.Item.save"),"%v %s",e,b.m.why)
    list:=make([dynamic]Conflict_View,context.temp_allocator)
    why:string
    _,re:=resolve(&b.p.workspace,b.p.host,{file="nx:shop.Item.save",whole=.Ours},&list,&why)
    testing.expectf(t,re==.None,"%v %s",re,why)
    _,_,e=push(&b.p,&b.m,{},nil)
    testing.expectf(t,e==.None,"%v %s",e,b.m.why)
    _,pe=pull(&a.p,&a.m,"",nil)
    testing.expect(t,pe==.None)
    mine,theirs:=vcs.nx_sample_read(a.root),vcs.nx_sample_read(b.root)
    testing.expect(t,mine==theirs && differs(t,&a,a.root,shop(2,3,mine==vcs.nx_sample_code(t,&a.s,shop(2,3,7))?7:8))=="")
    // A new machine has the code of the last commit, and of the ones before only
    // what says which changed: a log and a diff of a merge read all the same.
    x:Solo
    if personal_copy(t,&a,&x,"phone") {
        testing.expect_value(t,differs(t,&x,x.root,shop(2,3,mine==vcs.nx_sample_code(t,&a.s,shop(2,3,7))?7:8)),"")
        rows:=make([dynamic]Log_Row,context.temp_allocator)
        testing.expect_value(t,log(&x.p.workspace,&x.m,0,&rows),vcs.Error.None)
        merges,away:=0,0
        for row in rows {
            touched:=make([dynamic]Changed,context.temp_allocator)
            testing.expect_value(t,changes(&x.p.workspace,row.revision,&touched),vcs.Error.None)
            _,_,_,here,ce:=code_changes(&x.p.workspace,row.revision)
            testing.expect_value(t,ce,vcs.Error.None)
            merges+=int(len(row.commit.parents)>1)
            away+=int(!here)
            if here {continue}
            testing.expect_value(t,files_ensure(&x.p,&x.m,row.revision),vcs.Error.None)
            for parent in row.commit.parents {testing.expect_value(t,files_ensure(&x.p,&x.m,parent),vcs.Error.None)}
        }
        testing.expectf(t,merges>=2 && away>0,"%d merges, %d with records on the server alone",merges,away)
    }
    solo_close(&x)
    // A backup of the machine carries it whole too, uncommitted.
    vcs.nx_sample_write(t,a.root,shop(6,3,8))
    sent,_,we:=wip_push(&a.p,&a.m)
    testing.expectf(t,we==.None && sent!={},"%v %s",we,a.m.why)
    _,we2:=wip_pull(&b.p,&b.m,"",nil)
    testing.expectf(t,we2==.None && vcs.nx_sample_read(b.root)==vcs.nx_sample_read(a.root),"%v %s",we2,b.m.why)
}
