package client

import "core:os"
import "core:strings"
import "core:testing"
import vcs "kai:kai"
import "kai:kai/hub"

@(test)
linear_land_and_cleanup :: proc(t:^testing.T) {
    x:Solo
    if !solo_open(t,&x,"kai-land") {return}
    defer solo_close(&x)
    for name in ([]string{"temp","unknown","edited","protected"}) {
        before:=solo_stands(&x,"main")
        opened,e:=branch_start(&x.p,&x.m,name,"main","",false)
        if !testing.expectf(t,e==.None && opened.cloned_bytes+opened.copied_bytes>0 && opened.revision==revision_text(before),"%v %v %s",opened,e,x.m.why) {return}
        other:Project
        if !testing.expect_value(t,project_open(&other,opened.path,&x.s),vcs.Error.None) {return}
        write(t,opened.path,name,"first")
        commit(&other,&x.m,"first",nil,nil)
        write(t,opened.path,name,"second")
        source,ce:=commit(&other,&x.m,"second",nil,nil)
        testing.expect_value(t,ce,vcs.Error.None)
        project_close(&other)
        if name=="unknown" {write(t,opened.path,"unknown.txt","preserve me")}
        if name=="edited" {write(t,opened.path,name,"preserve me")}
        if name=="protected" {testing.expect_value(t,branch_protect(&x.p,&x.m,name,true),vcs.Error.None)}
        write(t,x.root,"target",name)
        target:=solo_commit(t,&x,"concurrent target change")
        for stale in ([]Land_Options{{expect_target=revision_text(before)},{expect_source=revision_text(before)}}) {
            _,se:=land(&x.p,&x.m,name,stale)
            testing.expect_value(t,se,vcs.Error.Target_Changed)
            testing.expect_value(t,solo_stands(&x,"main"),target)
            testing.expect(t,os.is_dir(opened.path))
        }
        result,le:=land(&x.p,&x.m,name,{expect_target=revision_text(target),expect_source=revision_text(source)})
        if !testing.expectf(t,le==.None && result.conflicts==0,"%v %v %s",le,result,x.m.why) {return}
        at:=solo_stands(&x,"main")
        c,_:=vcs.commit_get(&x.s,at,context.temp_allocator)
        testing.expect(t,len(c.parents)==1 && c.parents[0]==target && result.revision==revision_text(at))
        testing.expect_value(t,read_text(x.root,name),"second")
        testing.expect_value(t,read_text(x.root,"target"),name)
        switch name {
        case "temp": testing.expectf(t,result.removed && !os.exists(opened.path) && solo_stands(&x,name)=={},"%v",result)
        case "protected": testing.expectf(t,!result.removed && result.protected && solo_stands(&x,name)==at && project_exists(opened.path),"%v",result)
        case "edited","unknown":
            testing.expect(t,!result.removed && strings.contains(result.cleanup,"preserved"))
            testing.expect_value(t,read_text(opened.path,name=="edited"?name:"unknown.txt"),"preserve me")
        }
        reverted,re:=revert(&x.p,&x.m,result.revision,nil)
        testing.expectf(t,re==.None && reverted.commit!={} && !os.exists(path_join(x.root,name)),"%v %s",re,x.m.why)
    }
}

@(test)
land_refuses_conflicts_and_dirty_target :: proc(t:^testing.T) {
    x:Solo
    if !solo_open(t,&x,"kai-land-conflicts") {return}
    defer solo_close(&x)
    branch_new(&x.p,&x.m,"task")
    write(t,x.root,"a.txt","task")
    source:=solo_commit(t,&x,"task")
    solo_switch(t,&x,"main")
    write(t,x.root,"a.txt","target")
    _,e:=land(&x.p,&x.m,"task")
    testing.expect_value(t,e,vcs.Error.Dirty_Workspace)
    target:=solo_commit(t,&x,"target")
    result,le:=land(&x.p,&x.m,"task")
    testing.expectf(t,le==.Merge_Conflicts && result.conflicts==1 && len(result.conflict_paths)==1 && result.conflict_paths[0]=="a.txt","%v %v",le,result)
    testing.expect_value(t,solo_stands(&x,"main"),target)
    testing.expect_value(t,solo_stands(&x,"task"),source)
    testing.expect_value(t,read_text(x.root,"a.txt"),"target")
}

@(test)
main_is_checked_before_branch_and_land :: proc(t:^testing.T) {
    a,b:Solo
    sv:hub.Server
    if !personal_open(t,&a,&sv,"kai-main") {return}
    stopped:=false
    defer if !stopped {hub.server_stop(&sv)}
    defer solo_close(&a)
    if !personal_copy(t,&a,&b,"desktop") {return}
    defer solo_close(&b)
    write(t,a.root,"new","remote")
    first,_,e:=push(&a.p,&a.m,{closing="advance main"},nil)
    testing.expect_value(t,e,vcs.Error.None)
    report,_:=status_report(&b.p,&b.m)
    testing.expect(t,report.remote_checked && report.sync=="behind" && report.shared_revision==revision_text(first) &&
        (report.ahead.? or_else -1)==0 && (report.behind.? or_else -1)==1)
    opened,be:=branch_start(&b.p,&b.m,"audio","","",true)
    if !testing.expectf(t,be==.None && opened.remote_checked && opened.revision==revision_text(first),"%v %v %s",be,opened,b.m.why) {return}
    write(t,b.root,"sound","clip")
    audio:=solo_commit(t,&b,"sound")
    write(t,a.root,"newer","remote again")
    second,_,pe:=push(&a.p,&a.m,{closing="advance again"},nil)
    testing.expect_value(t,pe,vcs.Error.None)
    working:=vcs.repo_working(&b.p.workspace.repo)
    _,ue:=pull(&b.p,&b.m,"",nil)
    testing.expect_value(t,ue,vcs.Error.Missing)
    testing.expect_value(t,vcs.repo_working(&b.p.workspace.repo),working)
    testing.expect_value(t,solo_stands(&b,"audio"),audio)
    branch,_:=branch_report(&b.p,&b.m)
    testing.expect(t,branch.revision==revision_text(audio) && branch.shared_revision=="" && branch.ahead==nil && branch.behind==nil)
    _,_,sent:=push(&b.p,&b.m,{},nil)
    testing.expect_value(t,sent,vcs.Error.None)
    solo_switch(t,&b,"main")
    _,stale:=land(&b.p,&b.m,"audio",{expect_target=revision_text(first)})
    testing.expect_value(t,stale,vcs.Error.Target_Changed)
    testing.expect_value(t,solo_stands(&b,"main"),first)
    result,le:=land(&b.p,&b.m,"audio")
    if !testing.expectf(t,le==.None && result.published && result.removed && result.shared_cleanup=="removed","%v %v %s",le,result,b.m.why) {return}
    tip:=solo_stands(&b,"main")
    latest,_:=vcs.commit_get(&b.s,tip,context.temp_allocator)
    testing.expect(t,len(latest.parents)==1 && latest.parents[0]==second)
    testing.expect_value(t,refresh(&a.p,&a.m),vcs.Error.None)
    shared,_:=branch_shared(&a.p,&a.m,"main")
    testing.expect_value(t,shared,tip)
    _,exists:=branch_shared(&a.p,&a.m,"audio")
    testing.expect(t,!exists)
    hub.server_stop(&sv)
    stopped=true
    status,_:=status_report(&b.p,&b.m)
    br,_:=branch_report(&b.p,&b.m)
    testing.expect(t,status.offline && br.offline && !status.remote_checked && !br.remote_checked && status.sync=="offline" && br.sync=="offline" && status.ahead==nil && status.behind==nil)
    pulled,offline:=pull(&b.p,&b.m,"",nil)
    testing.expectf(t,offline==.None && pulled.offline && !pulled.up_to_date,"%v %v",offline,pulled)
    local,oe:=branch_start(&b.p,&b.m,"later","main","",true)
    testing.expect(t,oe==.None && local.offline && local.revision==revision_text(tip))
    write(t,b.root,"offline","saved")
    saved:=solo_commit(t,&b,"offline")
    solo_switch(t,&b,"main")
    _,blocked:=land(&b.p,&b.m,"later")
    testing.expect_value(t,blocked,vcs.Error.Unreachable)
    _,blocked=merge(&b.p,&b.m,"later",nil)
    testing.expect_value(t,blocked,vcs.Error.Unreachable)
    testing.expect(t,solo_stands(&b,"main")==tip && solo_stands(&b,"later")==saved)
}

@(test)
land_skips_empty_and_retires_missing_folders :: proc(t:^testing.T) {
    a:Solo
    sv:hub.Server
    if !personal_open(t,&a,&sv,"kai-land-empty") {return}
    defer hub.server_stop(&sv)
    defer solo_close(&a)
    for name in ([]string{"empty","reverted","gone"}) {
        base:=solo_stands(&a,"main")
        working:=vcs.repo_working(&a.p.workspace.repo)
        opened,e:=branch_start(&a.p,&a.m,name,"","",false)
        if !testing.expect_value(t,e,vcs.Error.None) {return}
        other:Project
        if !testing.expect_value(t,project_open(&other,opened.path,&a.s),vcs.Error.None) {return}
        if name!="empty" {
            write(t,opened.path,"new","committed")
            _,ce:=commit(&other,&a.m,"add",nil,nil)
            testing.expect_value(t,ce,vcs.Error.None)
        }
        if name=="reverted" {
            testing.expect(t,os.remove(path_join(opened.path,"new"))==nil)
            _,ce:=commit(&other,&a.m,"remove",nil,nil)
            testing.expect_value(t,ce,vcs.Error.None)
        }
        _,_,pe:=push(&other,&a.m,{},nil)
        testing.expect_value(t,pe,vcs.Error.None)
        project_close(&other)
        if name=="gone" {testing.expect(t,os.remove_all(opened.path)==nil)}
        result,le:=land(&a.p,&a.m,name)
        if !testing.expectf(t,le==.None && result.removed && !os.exists(opened.path) && result.shared_cleanup=="removed","%v %v %s",le,result,a.m.why) {return}
        testing.expect_value(t,len(a.p.workspace.repo.view.workspaces),1)
        testing.expect_value(t,refresh(&a.p,&a.m),vcs.Error.None)
        shared,_:=branch_shared(&a.p,&a.m,"main")
        _,exists:=branch_shared(&a.p,&a.m,name)
        testing.expect(t,!exists)
        if name=="gone" {
            testing.expect(t,result.cleanup=="folder already gone; branch removed" && result.published && result.published_commits==1 && shared!=base)
            testing.expect_value(t,read_text(a.root,"new"),"committed")
        } else {
            testing.expectf(t,result.already && result.commit=="" && !result.published && result.published_commits==0 && result.revision==revision_text(base),"%v",result)
            testing.expect_value(t,shared,base)
            testing.expect_value(t,solo_stands(&a,"main"),base)
            testing.expect_value(t,vcs.repo_working(&a.p.workspace.repo),working)
        }
    }
}

@(test)
branch_from_dirty_behind_and_diverged_main :: proc(t:^testing.T) {
    a,b:Solo
    sv:hub.Server
    if !personal_open(t,&a,&sv,"kai-branch-base") {return}
    defer hub.server_stop(&sv)
    defer solo_close(&a)
    if !personal_copy(t,&a,&b,"desktop") {return}
    defer solo_close(&b)
    local:=solo_stands(&b,"main")
    write(t,a.root,"remote","shared")
    tip,_,e:=push(&a.p,&a.m,{closing="advance"},nil)
    if !testing.expect_value(t,e,vcs.Error.None) {return}
    write(t,b.root,"local","uncommitted")
    isolated,be:=branch_start(&b.p,&b.m,"fresh","","",false)
    if !testing.expectf(t,be==.None && isolated.uncommitted_left_in_source && isolated.revision==revision_text(tip),"%v %v %s",be,isolated,b.m.why) {return}
    testing.expect_value(t,solo_stands(&b,"main"),local)
    testing.expect_value(t,read_text(b.root,"local"),"uncommitted")
    testing.expect_value(t,read_text(b.root,"remote"),"<missing>")
    testing.expect_value(t,read_text(isolated.path,"local"),"<missing>")
    testing.expect_value(t,read_text(isolated.path,"remote"),"shared")
    own:=solo_commit(t,&b,"diverge")
    for name in ([]string{"apart","inplace"}) {
        opened,oe:=branch_start(&b.p,&b.m,name,"","",name=="inplace")
        if !testing.expectf(t,oe==.None && opened.main_diverged && opened.revision==revision_text(own),"%v %v %s",oe,opened,b.m.why) {return}
        testing.expect_value(t,read_text(opened.path,"local"),"uncommitted")
        if name=="inplace" {solo_switch(t,&b,"main")}
        _,le:=land(&b.p,&b.m,name)
        testing.expect(t,le==.Target_Changed && strings.contains(b.m.why,"diverged"))
        testing.expect_value(t,solo_stands(&b,"main"),own)
    }
}

@(test)
land_counts_earlier_main_commits :: proc(t:^testing.T) {
    a:Solo
    sv:hub.Server
    if !personal_open(t,&a,&sv,"kai-land-count") {return}
    defer hub.server_stop(&sv)
    defer solo_close(&a)
    for name in ([]string{"one","two"}) {
        write(t,a.root,name,name)
        solo_commit(t,&a,name)
    }
    testing.expect_value(t,branch_new(&a.p,&a.m,"topic"),vcs.Error.None)
    write(t,a.root,"topic","new")
    solo_commit(t,&a,"topic")
    solo_switch(t,&a,"main")
    result,e:=land(&a.p,&a.m,"topic")
    testing.expectf(t,e==.None && result.published && result.published_commits==3,"%v %v %s",e,result,a.m.why)
}
