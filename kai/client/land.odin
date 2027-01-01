package client

import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"
import vcs "kai:kai"
import "kai:kai/authority"
import "kai:kai/remote"
import "kai:store"

Land_Options :: struct {
    expect_target,expect_source,message:string, // full revision addresses, never mutable commit ids
}

Land_Result :: struct {
    source,target,source_revision,target_revision,revision,commit:string,
    path,cleanup,shared_cleanup:string,
    removed,protected,published,already:bool,
    published_commits:int,
    conflicts:int,
    conflict_paths:[]string,
}

// Prepare an immutable commit without changing a single ref. An expected
// revision is compared with the actual base, including a newer shared main.
// commit_new rechecks both local tips in the turn that adopts the result.
land :: proc(p:^Project,t:^remote.Machine,name:string,options:=Land_Options{}) -> (result:Land_Result,error:vcs.Error) {
    w:=&p.workspace
    r:=&w.repo
    snapshot_said(w,t) or_return
    result.target=strings.clone(branch_current(w),context.temp_allocator)
    result.source=name
    t.why=""
    if result.target=="" || name==result.target || name==BRANCH_DEFAULT {
        t.why="choose a different source branch and switch to the target before landing"
        return result,.Invalid_Argument
    }
    c:=vcs.commit_get(r.s,vcs.repo_working(r),context.temp_allocator) or_return
    if in_conflict(w) {
        result.conflict_paths=conflict_paths(r.s,c.tree,vcs.commit_code_of(r,&c) or_return) or_return
        result.conflicts=len(result.conflict_paths)
        t.why="resolve the current conflicts before landing"
        return result,.Merge_Conflicts
    }
    if len(c.parents)!=1 || !(vcs.commit_empty(r,&c) or_return) {return result,.Dirty_Workspace}
    local:=c.parents[0]
    base:=local
    if result.target==BRANCH_DEFAULT {base=main_base(p,t,local,true) or_return}
    result.target_revision=revision_text(base)
    if options.expect_target!="" && options.expect_target!=result.target_revision {return result,.Target_Changed}
    b:=vcs.view_branch(&r.view,name)
    if b==nil {t.why=fmt.tprintf("no local branch %q",name);return result,.Missing}
    source:=vcs.branch_stands(r,b) or_return
    result.protected=b.protected
    result.source_revision=revision_text(source)
    if source=={} || options.expect_source!="" && options.expect_source!=result.source_revision {
        t.why=fmt.tprintf("the verified source %s changed. Verify its current revision again",name)
        return result,.Target_Changed
    }
    source_workspace:=vcs.view_branch_workspace(&r.view,name)
    source_open:bool
    if source_workspace!={} {result.path,source_open=vcs.workspace_folder(r.s,r.id,source_workspace)}
    files_ensure(p,t,base) or_return
    files_ensure(p,t,source) or_return
    for ancestor in merge_bases(r,{base,source}) {files_ensure(p,t,ancestor) or_return}
    tree:=vcs.parents_tree(r,{base,source}) or_return
    code:=vcs.parents_code(r,{base,source}) or_return
    result.conflict_paths=conflict_paths(r.s,tree,code) or_return
    if len(result.conflict_paths)>0 {
        result.conflicts=len(result.conflict_paths)
        t.why=fmt.tprintf("resolve the conflicts on %s before landing. %s is unchanged",name,result.target)
        return result,.Merge_Conflicts
    }
    parent:=vcs.commit_get(r.s,base,context.temp_allocator) or_return
    tip:=base
    result.already=tree==parent.tree && code==(vcs.repo_code(r,base) or_return)
    if !result.already {
        message:=options.message
        if message=="" {message=fmt.tprintf("Land %s",name)}
        now:=time.now()._nsec
        next:=vcs.Commit{id=vcs.random_id(vcs.Commit_Id),parents={base},tree=tree,description=message,created=now,written=now,author=r.identity.key}
        vcs.commit_code_set(r,&next,code) or_return
        tip=vcs.commit_put(r.s,&next,&r.identity) or_return
        result.commit=commit_text(next.id)
    }
    if result.target==BRANCH_DEFAULT {
        if l,linked:=remote.machine_link_of(t,r.id);linked {
            refs:=remote.machine_refs(t,l.repo) or_return
            held:=authority.refs_branch(&refs,BRANCH_DEFAULT)
            if held!={} && !reaches(r.s,{base},held) {return result,.Target_Changed}
            count:=0
            if !result.already {
                if why:=push_refused(p);why!="" {t.why=why;return result,.Invalid_Argument}
                if (remote.machine_repo(t,l.repo) or_return).visibility==.Public {
                    secrets_refuse(r.s,&r.graph,t,"the landing",{held},tip,tip) or_return
                }
                if r.fits!=nil {r.fits(r,tree) or_return}
                vcs.graph_extend(&r.graph,r.s,{tip}) or_return
                count=exclusive_count(&r.graph,tip,held) or_return
            }
            if e:=publish_land(p,t,l,&refs,tip,source,&result,count);e!=.None {
                if e==.Unreachable {t.why="offline: your local branch is preserved. Check main after reconnecting before retrying"}
                return result,e
            }
        }
    }

    take:=vcs.Take{what=fmt.tprintf("land %s",name),verify=true,expected=local,target=result.target,source=name,source_tip=source}
    if _,e:=vcs.workspace_new(w,{tip},take=take);e!=.None {
        if result.published {t.why="published on main. Pull main to reconcile local changes"}
        return result,e
    }
    t.why=""
    result.revision=revision_text(tip)
    if source_workspace!={} {
        if source_open {
            finish_folder(p,&result,source,tip,source_workspace)
        } else {
            finish_missing(p,&result,source,source_workspace)
        }
    }
    result.removed=vcs.view_branch(&r.view,name)==nil
    return
}

// The files of tree and the declarations of code in conflict, as kai resolve
// takes them, in the temp allocator.
@(private)
conflict_paths :: proc(s:^store.Store,tree,code:store.Hash) -> (paths:[]string,error:vcs.Error) {
    list:=make([dynamic]string,context.temp_allocator)
    if (vcs.tree_totals(s,tree) or_return).conflicts>0 {
        files:=make([dynamic]vcs.File,context.temp_allocator)
        vcs.tree_files(s,tree,&files,context.temp_allocator) or_return
        for f in files {if f.kind==.Conflict {append(&list,f.path)}}
    }
    held:=make([dynamic]vcs.Code_Conflict,context.temp_allocator)
    vcs.code_conflicts(s,code,&held) or_return
    for x in held {append(&list,x.path)}
    return list[:],.None
}

// publish uses the server's conditional branch move. A competing publication
// never triggers an automatic pull or a retry with a different parent.
@(private)
publish_land :: proc(p:^Project,t:^remote.Machine,l:remote.Link,refs:^authority.Refs,tip,source:vcs.Revision,result:^Land_Result,count:int) -> (error:vcs.Error) {
    if result.already {
        if authority.refs_branch(refs,result.source)=={} {return}
        if authority.refs_branch(refs,BRANCH_DEFAULT)!=tip {
            result.shared_cleanup="preserved: local main has not been published"
            return
        }
    }
    paused:=vcs.workspace_pause(&p.workspace)
    defer resume_workspace(&paused,&error)
    se:remote.Session
    repo_connect(t,l,&se,within=BACKUP_WAIT) or_return
    defer remote.session_close(&se)
    if !result.already {
        if e:=push_send(p,t,&se,l,refs,BRANCH_DEFAULT,tip);e!=.None {
            if e==.Stale {return .Target_Changed}
            return e
        }
        result.published,result.published_commits,result.revision=true,count,revision_text(tip)
    }
    // A squash has no ancestry edge to the original source. Retire only
    // that exact revision, never a newer publication or a protected branch.
    for b in refs.branches {
        if b.name!=result.source {continue}
        if b.protected || result.protected {result.shared_cleanup="protected";break}
        result.shared_cleanup="preserved: shared source changed or unavailable"
        if b.target!=source {break}
        if moved,e:=remote.branch_move(&se,l.repo,b.name,source,{},force=true);e==.None && moved.held=={} {
            result.shared_cleanup="removed"
            remote.machine_refs_sync(t,&se,l.repo)
        }
        break
    }
    return
}

// A deleted managed folder has no lock to take. Recheck its identity,
// absence and the committed tip in one repository turn. Keep any edits
// previously captured by a snapshot, even though the files are gone.
@(private)
finish_missing :: proc(p:^Project,result:^Land_Result,source:vcs.Revision,id:vcs.Workspace_Id) {
    w:=&p.workspace
    r:=&w.repo
    name:=result.source
    result.cleanup="preserved: workspace busy or changed"
    if result.protected || result.path!=folder_real(cow_workspace_path(r.s,w.root,r.id,name,p.host)) {return}
    if vcs.repo_enter(r)!=.None {return}
    defer vcs.repo_leave(r)
    b:=vcs.view_branch(&r.view,name)
    if b==nil || b.protected || vcs.view_branch_workspace(&r.view,name)!=id {return}
    if at,e:=vcs.branch_stands(r,b);e!=.None || at!=source {return}
    if folder,open:=vcs.workspace_folder(r.s,r.id,id);open || folder!=result.path {return}
    if _,e:=os.lstat(result.path,context.temp_allocator);e!=.Not_Exist {return}
    if kept,e:=vcs.workspace_closed(r,id,result.path,missing=true);e!=.None || kept!={} {return}
    if vcs.branch_advance(r,name,source,{})==.None {result.cleanup="folder already gone; branch removed"}
}

// A folder can be open without a writer. Acquire its actual lock and inspect
// the files before closing it. Never recursively delete a checkout.
@(private)
finish_folder :: proc(p:^Project,result:^Land_Result,source,tip:vcs.Revision,id:vcs.Workspace_Id) {
    w:=&p.workspace
    r:=&w.repo
    folder,name:=result.path,result.source
    result.cleanup="preserved: workspace busy or changed"
    user_folder:=folder!=folder_real(cow_workspace_path(r.s,w.root,r.id,name,p.host))
    if sandbox_active(folder) {result.cleanup="preserved: active sandbox";return}
    other:=new(Project,context.temp_allocator)
    if project_open(other,folder,r.s,p.host)!=.None {return}
    defer project_close(other)
    ow:=&other.workspace
    if ow.repo.id!=r.id || ow.repo.workspace!=id || branch_current(ow)!=name || ow.closing {return}
    b:=vcs.view_branch(&ow.repo.view,name)
    if b==nil || b.protected!=result.protected {return}
    if at,e:=vcs.branch_stands(&ow.repo,b);e!=.None || at!=source {return}
    if pending,e:=vcs.workspace_pending(r.s,folder,ow.options.checkouts);e!=.None || pending!="" {
        result.cleanup=fmt.tprintf("preserved: uncommitted or unknown file %s",pending)
        return
    }
    if result.protected || user_folder {
        if _,e:=vcs.workspace_new(ow,{tip},take={verify=true,expected=source,target=name});e==.None {
            result.cleanup=result.protected?"protected branch updated":"preserved: user-selected folder updated"
            vcs.repo_refresh(r)
        } else if user_folder {
            result.cleanup="preserved: user-selected folder"
        }
        return
    }
    ignored:=make([dynamic]vcs.Ignored,context.temp_allocator)
    if vcs.workspace_ignored(ow,&ignored)!=.None {return}
    for f in ignored {
        if f.path!=vcs.STATE_FOLDER+"/" {
            result.cleanup=fmt.tprintf("preserved: unknown file %s",f.path)
            return
        }
    }
    if entries,de:=os.read_directory_by_path(path_join(folder,vcs.STATE_FOLDER),-1,context.temp_allocator);de==nil {
        for entry in entries {
            switch entry.name {
            case "workspace","lock","index","closing","nx","nx-base","nx-catalog","nx-checked","nx-tests","packs":
            case:
                result.cleanup=fmt.tprintf("preserved: unknown state entry %s/%s",vcs.STATE_FOLDER,entry.name)
                return
            }
        }
    }
    if _,_,e:=vcs.workspace_forget(ow,clean_at=source);e!=.None {return}
    if os.exists(folder) {result.cleanup="preserved: files appeared during cleanup";return}
    os.remove(os.dir(folder))
    if vcs.branch_advance(r,name,source,{})==.None {result.cleanup="removed"}
}

// Partial workspaces may not materialize every conflicting file.
workspace_conflicts :: proc(w:^vcs.Workspace) -> []string {
    if c,e:=vcs.commit_get(w.repo.s,vcs.repo_working(&w.repo),context.temp_allocator);e==.None {
        code,ce:=vcs.commit_code_of(&w.repo,&c)
        if paths,pe:=conflict_paths(w.repo.s,c.tree,code);ce==.None && pe==.None && len(paths)>0 {return paths}
    }
    out:=make([]string,len(w.state.conflicts),context.temp_allocator)
    for f,i in w.state.conflicts {out[i]=f.path}
    return out
}

// Whether the working copy holds a file or a declaration of its Nexus code in conflict.
in_conflict :: proc(w:^vcs.Workspace) -> bool {return len(w.state.conflicts)>0 || w.code_conflicts>0}

// n files, or what they are when declarations are among them, in the temp allocator.
conflicts_count :: proc(w:^vcs.Workspace,n:int) -> string {
    switch {
    case w.code_conflicts==0: return fmt.tprintf("%d %s",n,n==1?"file":"files")
    case len(w.state.conflicts)==0: return fmt.tprintf("%d %s",n,n==1?"declaration":"declarations")
    }
    return fmt.tprintf("%d files and declarations",n)
}

conflicts_are :: proc(w:^vcs.Workspace,n:int) -> string {
    return fmt.tprintf("%s %s",conflicts_count(w,n),n==1?"is":"are")
}
