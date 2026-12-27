Upgrading to Chassis 7
======================

.. highlight:: console

Chassis 7.0.0 moves from Ubuntu 24.04 to Ubuntu 26.04, and from MySQL 8.0 to MySQL 8.4. PHP 8.3 is still the default
version of PHP.

Vagrant can't change the version of Ubuntu in a VM you already have, so you'll need to replace your VM with a new one.
Until you do, it will stay on the older version of Ubuntu.

.. warning::
   Replacing your VM deletes its database, so back it up first. Anything else you've saved inside the VM, and not in
   your Chassis folder, will be deleted too.

   Your themes, plugins, uploads and configuration files are in your Chassis folder on your computer, so they aren't
   affected.

Back up your database
---------------------

Do this before you update Chassis. Run these commands in your Chassis folder::

   $ vagrant up
   $ vagrant ssh
   $ cd /vagrant
   $ wp db export chassis-7-upgrade.sql
   $ exit

Check that ``chassis-7-upgrade.sql`` is in your Chassis folder and isn't empty before you continue. This only backs up
your WordPress database. If you've added other databases, export those as well.

.. note::
   If you use the `db_backup`_ extension, update it before you replace your VM, as older versions stop ``vagrant up``
   from finishing::

      $ cd extensions/db_backup
      $ git pull

   It can also back up your database when you run ``vagrant destroy``, and restore it when you run ``vagrant up``. If you
   see ``Backup saved to chassis-backup.sql`` when you destroy your VM, you can skip the import step below. We still
   recommend making your own backup first.

.. _db_backup: https://github.com/Chassis/db_backup

Replace your VM
---------------

1. Update Chassis::

      $ git pull --rebase
      $ git submodule update --init --recursive

2. Delete your old VM, and create a new one::

      $ vagrant destroy
      $ vagrant up

   Vagrant downloads the new base box the first time, which is about 1 GB.

3. Import your database::

      $ vagrant ssh
      $ cd /vagrant
      $ wp db import chassis-7-upgrade.sql
      $ wp cache flush
      $ exit

4. Check your site, then delete ``chassis-7-upgrade.sql``.

Once all of your Chassis projects are on version 7, you can delete the older base boxes to free up disk space::

   $ vagrant box prune --name chassis/chassis

If something goes wrong
-----------------------

* **An extension stops** ``vagrant up`` **from finishing.** It may not support Ubuntu 26.04 yet. Try
  :doc:`updating the extension </extend>`. If that doesn't help, remove it for now and run ``vagrant provision``.
* **You've added your own MySQL settings.** MySQL 8.4 won't start if it finds a setting that it no longer supports, such
  as ``ssl`` or ``default_authentication_plugin``. Remove those from the ``mysql`` section of your configuration.
* **You use your own base box.** If you've set ``_mode`` to ``custom``, Chassis will keep using the box you've chosen.

If you're still stuck, please `open an issue`_.

.. _open an issue: https://github.com/Chassis/Chassis/issues
