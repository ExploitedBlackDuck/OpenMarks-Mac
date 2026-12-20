"""OpenMarks desktop pilot for a local, user-selected test directory."""
import os
from pathlib import Path
import sys
import webbrowser
from session import Session, encode, matches, HERE, WORKER

sys.path.insert(0, str(HERE/"Recovery" if (HERE/"Recovery").is_dir() else HERE.parent/"storage"))
from recover import read_source, exists
from protected import ProtectedSession
import tkinter as tk
from tkinter import filedialog, messagebox, simpledialog, ttk

MODES = ("All bookmarks","Favorites","Unread","Archived","Trash")


class Desktop:
    def __init__(self, root):
        self.root = root
        self.session = None
        self.index = {}
        self.query = tk.StringVar()
        self.mode = tk.StringVar(value=MODES[0])
        self.notice = tk.StringVar(value="Choose a local test library. Keep an independent backup.")
        self.summary = tk.StringVar(value="No library open")
        self.page = 0
        root.title("OpenMarks · Desktop pilot")
        root.geometry("952x650")
        root.minsize(748,495)
        root.configure(background="#f4f7f6")
        style = ttk.Style()
        style.theme_use("clam")
        style.configure(".",background="#f4f7f6",foreground="#183935",font=("TkDefaultFont",10))
        style.configure("TButton",padding=(11,7),background="white",bordercolor="#d0deda")
        style.map("TButton",background=[("active","#e3f3ed")])
        style.configure("Accent.TButton",background="#00675f",foreground="white")
        style.map("Accent.TButton",background=[("active","#00534d")])
        style.configure("Treeview",fieldbackground="white",background="white",rowheight=36,borderwidth=0)
        style.map("Treeview",background=[("selected","#d4f1e9")],foreground=[("selected","#103e35")])
        style.configure("Treeview.Heading",font=("TkDefaultFont",10,"bold"),padding=6)
        frame = ttk.Frame(root,padding=20)
        frame.pack(fill="both",expand=True)
        top = ttk.Frame(frame)
        top.pack(fill="x")
        ttk.Label(top,text="OpenMarks",font=("TkDefaultFont",21,"bold")).pack(side="left")
        ttk.Label(top,textvariable=self.summary).pack(side="left",padx=16)
        for label,fn in [("Recover",self.recover),("Open",self.open),("New library",self.new)]:
            self.button(top,label,fn,side="right")
        self.location = ttk.Label(frame,foreground="#41615a",wraplength=700)
        self.location.pack(fill="x",pady=(5,14))
        tools = ttk.Frame(frame)
        tools.pack(fill="x",pady=(0,12))
        ttk.Label(tools,text="Search").pack(side="left",padx=(0,8))
        self.search = ttk.Entry(tools,textvariable=self.query)
        self.search.pack(side="left",fill="x",expand=True,ipady=6)
        self.query.trace_add("write",lambda *_: self.refresh())
        self.filter = ttk.Combobox(tools,values=MODES,textvariable=self.mode,state="readonly",width=17)
        self.filter.pack(side="left",padx=10,ipady=4)
        self.filter.bind("<<ComboboxSelected>>",lambda e:self.refresh())
        self.add = self.button(tools,"+ Add bookmark",lambda:self.editor(None),accent=True)
        box = ttk.Frame(frame)
        box.pack(fill="both",expand=True)
        self.list = ttk.Treeview(box,columns=("favorite","title","collection","status"),
                                 selectmode="browse",show="headings",height=2)
        for field,label,width in [("favorite","Star",55),("title","Bookmark",362),
                                  ("collection","Collection",188),("status","Status",105)]:
            self.list.heading(field,text=label,anchor="w")
            self.list.column(field,width=width,minwidth=45,stretch=field in ("title","collection"))
        scroll = ttk.Scrollbar(box,orient="vertical",command=self.list.yview)
        self.list.configure(yscrollcommand=scroll.set)
        scroll.pack(side="right",fill="y")
        self.list.pack(fill="both",expand=True)
        self.list.bind("<<TreeviewSelect>>",lambda e:self.selected())
        self.list.bind("<Double-Button-1>",lambda e:self.act("Edit") if self.list.identify_row(e.y) else None)
        self.list.bind("<Return>",lambda e:self.act("Edit"))
        self.detail = ttk.Label(frame,wraplength=670)
        self.detail.pack(fill="x",pady=(8,4))
        actions = ttk.Frame(frame)
        actions.pack(fill="x",pady=5)
        self.commands = {name:self.button(actions,name,lambda n=name:self.act(n))
                         for name in ("Edit","Open site","Favorite","Trash")}
        self.next = self.button(actions,"Next",lambda:self.refresh(self.page+1),side="right")
        self.prev = self.button(actions,"Previous",lambda:self.refresh(self.page-1),side="right")
        self.pages = ttk.Label(actions)
        self.pages.pack(side="right",padx=7)
        bottom = ttk.Frame(frame)
        bottom.pack(fill="x",pady=(8,0))
        self.lock_button = self.button(bottom,"Lock",self.lock,side="right")
        self.backup = self.button(bottom,"Backup",self.publish,side="right")
        self.export = self.button(bottom,"Export JSON",self.save_copy,side="right")
        ttk.Label(bottom,textvariable=self.notice,foreground="#28534c",wraplength=386).pack(side="left")
        root.bind("<Control-l>",lambda e:self.lock())
        root.bind("<Control-f>",lambda e:self.search.focus_set())
        root.bind("<Control-n>",lambda e:self.editor(None) if self.session else None)
        self.refresh()

    def button(self,parent,text,fn,side="left",accent=False):
        button = ttk.Button(parent,text=text,command=lambda:self.invoke(fn),
                            style="Accent.TButton" if accent else "TButton")
        button.pack(side=side,padx=3)
        return button

    def invoke(self, fn):
        try:
            fn()
        except Exception as e:
            messagebox.showerror("OpenMarks",str(e),parent=self.root)

    def use(self,session):
        if self.session and self.session is not session and self.session.protected:
            self.session.lock()
        self.session = session
        location = str(session.folder)
        prefix = "Encrypted  ·  " if session.protected else "Plaintext  ·  "
        self.location.config(text=prefix + (location if len(location) <= 112 else location[:36] + "…" + location[-72:]))
        self.mode.set(MODES[0])
        self.query.set("")
        self.notice.set(session.notice)
        self.refresh()

    def lock(self):
        if not self.session or not self.session.protected or self.root.grab_current():
            return
        self.session.lock()
        self.session = None
        self.location.config(text="")
        self.summary.set("Locked")
        self.mode.set(MODES[0])
        self.query.set("")
        self.notice.set("Locked. Choose Open and enter your passphrase to unlock.")
        self.refresh()

    def password(self, creating=False):
        prompt = "Use at least 12 characters. The passphrase can't be reset." if creating else "Library passphrase"
        first = simpledialog.askstring("OpenMarks", prompt, show="*", parent=self.root)
        if first is None:
            return None
        if creating:
            if len(first) < 12:
                raise ValueError("Use at least 12 characters.")
            repeat = simpledialog.askstring("OpenMarks", "Repeat the new passphrase", show="*", parent=self.root)
            if repeat is None:
                return None
            if first != repeat:
                raise ValueError("The passphrases don't match.")
        if not first:
            raise ValueError("Enter the library passphrase.")
        return first

    def new(self, archive=None, prefs=None, source=None):
        protect = messagebox.askyesnocancel("Protect the new library?",
            "Yes creates an encrypted library and encrypted backups.\n"
            "No stores bookmarks, notes and files in plaintext.\n"
            "Any existing copies stay as they are.", parent=self.root)
        if protect is None:
            return
        if protect:
            password = self.password(True)
            if password is None:
                return
        parent = self.destination(source)
        if parent:
            if protect:
                self.use(ProtectedSession.create(parent, password, archive, prefs))
            else:
                self.use(Session.create(parent, archive))

    def destination(self, source):
        parent = filedialog.askdirectory(title="Choose a private location for the new library folder")
        if not parent:
            return None
        for folder in (source, self.session.folder if self.session else None):
            if folder and Path(folder).is_dir() and Path(parent).resolve().is_relative_to(Path(folder).resolve()):
                raise ValueError("Choose a destination outside the existing library.")
        return parent

    def open(self):
        path = filedialog.askdirectory(title="Select a desktop pilot library folder")
        if not path:
            return
        if exists(Path(path)/"Library.omlock"):
            password = self.password()
            if password is not None:
                self.use(ProtectedSession.open(path, password))
        else:
            self.use(Session.open(path))

    def recover(self):
        choice = messagebox.askyesnocancel("Recover in a new library",
            "Is your source a folder?\n\nYes · closed profile or complete revision folder\nNo · full JSON or encrypted backup")
        if choice is None:
            return
        source = (filedialog.askdirectory if choice else filedialog.askopenfilename)(title="Choose a recovery source")
        if not source:
            return
        encrypted = (exists(Path(source)/"Library.omlock") if choice else Path(source).suffix.lower()==".omlock")
        password = self.password() if encrypted else None
        if encrypted and password is None:
            return

        def secret():
            if password is None:
                raise ValueError("The source changed. Preview it again.")
            return password

        doc, prefs, kind = read_source(source,secret)
        header = doc["library"][0]
        message = ("The new library will use the same passphrase. Temporary plaintext files aren't needed."
                   if encrypted else "Next, choose whether to encrypt the new library.")
        if prefs:
            message += "\nEncrypted libraries retain portable profiles and searches. Plain ones omit them."
        if not messagebox.askokcancel("Confirm the library and revision",
                f'{kind} · {len(doc["bookmarks"])} bookmarks · {len(doc["attachments"])} files\n'
                f'Library {header["library_id"]} · revision {header["revision"]}\n\n' + message,
                parent=self.root):
            return
        if encrypted:
            dest = self.destination(source)
            if dest:
                self.use(ProtectedSession.restore(dest, source, password, reviewed=(doc,prefs)))
        else:
            self.new(encode(doc), prefs, source)

    def publish(self):
        label = "encrypted" if self.session.protected else "plaintext"
        folder = filedialog.askdirectory(title=f"Choose a {label} backup destination for this session")
        if folder:
            self.session.backup(folder)
            self.notice.set(self.session.notice)

    def save_copy(self):
        if self.session.protected and not messagebox.askokcancel("Export unencrypted data?",
                "This writes all bookmarks, notes, attachments, Trash and source text in plaintext. "
                "Use Backup to keep a protected copy.", parent=self.root, default="cancel"):
            return
        target = filedialog.asksaveasfilename(title="Save new plaintext JSON",initialfile="OpenMarks.json",
                                              defaultextension=".json",confirmoverwrite=False)
        if target:
            self.session.export(target, allow_plaintext=True)
            self.notice.set(self.session.notice)

    def refresh(self,page=0):
        rows = [] if not self.session else self.session.state["bookmarks"]
        found = [b for b in rows if matches(b,self.mode.get(),self.query.get())]
        found.sort(key=lambda b:(b["modified"],b["id"]),reverse=True)
        pages = max(1,(len(found)+99)//100)
        self.page = max(0,min(page,pages-1))
        self.pages.config(text=f"{self.page+1} / {pages}")
        self.prev.configure(state="normal" if self.page else "disabled")
        self.next.configure(state="normal" if self.page+1 < pages else "disabled")
        if self.session:
            label = "match" if len(found) == 1 else "matches"
            self.summary.set(f'{len(found)} {label}  ·  rev {self.session.state["revision"]}')
        self.lock_button.configure(state="normal" if self.session and self.session.protected else "disabled")
        for button in (self.add,self.backup,self.export):
            button.configure(state="normal" if self.session else "disabled")
        self.list.delete(*self.list.get_children())
        self.index.clear()
        for b in found[100*self.page:100*(self.page+1)]:
            ident = self.list.insert("","end",values=("★" if b["favorite"] else "", b["title"],
                                                      b["collection"],b["status"].capitalize()))
            self.index[ident] = b
        self.selected()

    def selected(self):
        selection = self.list.selection()
        b = self.index.get(selection[0]) if selection else None
        for label, button in self.commands.items():
            button.configure(state="normal" if b and (label=="Trash" or b["trashed"] is None) else "disabled")
        self.commands["Trash"].configure(text="Restore" if b and b["trashed"] else "Trash")
        self.commands["Favorite"].configure(text="Unstar" if b and b["favorite"] else "Favorite")
        self.detail.configure(text=b["url"][:180] if b else "Select a bookmark to see its address.")
        return b

    def act(self, action):
        b = self.selected()
        if not b:
            return
        if action=="Trash":
            self.session.change("restore" if b["trashed"] else "trash",ids=[b["id"]])
        elif b["trashed"]:
            return
        elif action=="Favorite":
            self.session.change("favorite",ids=[b["id"]])
        elif action=="Edit":
            self.editor(b)
            return
        else:
            if messagebox.askyesno("Open website?",b["url"]):
                if not webbrowser.open(b["url"],new=2):
                    raise ValueError("Couldn't launch the browser.")
                self.session.change("opened",ids=[b["id"]])
            else:
                return
        self.notice.set(self.session.notice)
        self.refresh(self.page)

    def editor(self, item):
        row = item or {"title":"","url":"","description":"","collection":"Unsorted","tags":[],
                       "status":"unread","notes":"","favorite":False}
        window = tk.Toplevel(self.root)
        window.title("Edit bookmark" if item else "Add bookmark")
        window.transient(self.root)
        window.minsize(470,470)
        form = ttk.Frame(window,padding=16)
        form.pack(fill="both",expand=True)
        fields = {}
        for key, label, height in [("url","Address",1),("title","Title",1),("collection","Collection path",1),
                                    ("tags","Tags · one per line",2),("description","Description",2),("notes","Notes",5)]:
            ttk.Label(form,text=label).pack(anchor="w")
            value = "\n".join(row[key]) if key=="tags" else row[key]
            control = tk.Text(form,width=55,height=height,wrap="word",font="TkTextFont",undo=True,
                              padx=7,pady=4,relief="solid",borderwidth=1)
            control.insert("1.0",value)
            control.pack(fill="both",expand=key=="notes",pady=(2,6))
            fields[key] = control
        line = ttk.Frame(form)
        line.pack(fill="x",pady=6)
        favorite = tk.BooleanVar(value=row["favorite"])
        status = tk.StringVar(value=row["status"])
        ttk.Checkbutton(line,text="Favorite",variable=favorite).pack(side="left")
        ttk.Combobox(line,state="readonly",values=["read","unread","archived"],textvariable=status,width=10).pack(side="left")

        def save():
            data = {k:v.get("1.0","end-1c") for k,v in fields.items()}
            data["tags"] = list(dict.fromkeys(t.strip() for t in data["tags"].split("\n") if t.strip()))
            data.update(favorite=favorite.get(),status=status.get())
            if item:
                data["id"] = item["id"]
            elif any(b["url"]==data["url"] for b in self.session.state["bookmarks"]):
                if not messagebox.askyesno("Repeated address","Keep a separate bookmark for this address?",parent=window):
                    return
            try:
                self.session.change("save",item=data)
            except (OSError,ValueError) as e:
                messagebox.showerror("Couldn’t save",str(e),parent=window)
                return
            window.destroy()
            self.notice.set(self.session.notice)
            self.refresh(self.page)

        self.button(line,"Save",save,side="right",accent=True)
        self.button(line,"Cancel",window.destroy,side="right")
        window.bind("<Escape>",lambda e:window.destroy())
        window.wait_visibility()
        window.grab_set()
        fields["url"].focus_set()


if __name__ == "__main__":
    os.umask(0o077)
    root = tk.Tk()
    if not WORKER.is_file():
        messagebox.showerror("Missing worker","Build the Rust storage worker before opening the pilot.")
        root.destroy()
    else:
        Desktop(root)
        root.mainloop()
