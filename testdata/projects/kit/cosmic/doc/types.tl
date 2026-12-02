--- The records [`cosmic.doc`] answers with: a view, its entries, lookups, examples, answers and uses. [`cosmic.doc`]
--- names each of them ([`Doc.View`] is this module's [`View`]); they are declared here so its parts share them.
--- @public

local Sqlite = require("cosmic.sqlite")
local alias_members = require("cosmic.internal.alias_members")

local record Types
  --- A command of the view's program, which a row of `docs` describes: `cosmic test`, documented by the
  --- overview of [`cmd.cosmic.help.test`]. A lookup of `name` that also names a module points to the command,
  --- its row's page shows its `usage`, `about`, `options` and `examples` under it, and a search reads them with
  --- the row's own text.
  record Command
    --- The word that runs it.
    name: string
    --- The row that documents it, by its `module` and `symbol` as `docs` holds them.
    module: string
    --- That row's `symbol`: a field's own name where the module returns the record that declares it, "" for the
    --- module's own row.
    symbol: string
    --- Its options as its help prints them, nil for a command that takes none.
    options?: string
    --- Its one line on what it does, as its help prints it; nil for none.
    about?: string
    --- The line it is typed as, as its help's usage line has it ("prog pair [options] <device>"); nil for none.
    usage?: string
    --- Its examples as its help prints them, a line each; nil for none.
    examples?: string
  end
  --- One ordered database view and the owner of every module in it.
  record View
    --- The databases, in the order they are read.
    databases: {Sqlite.Handle}
    --- Which databases are public sources, by index: one covers only
    --- the modules it records as public ([`symbols.public_modules`]),
    --- the standard library's in the binary a project builds with, which
    --- is what the project sees of it. A project's own database, and
    --- every database inside cosmic's own tree, cover everything.
    public: {integer: boolean}
    --- The index of the database that covers each module: the first that holds it.
