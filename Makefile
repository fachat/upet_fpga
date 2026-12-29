BASE=$(shell git remote -v | cut -f 2- | sed -e "s%fachat/.*%fachat%g" | uniq )

REPOS=cbmio

clone: 
	test -d cbmio || git clone $(BASE)/csa_cbmio cbmio

update:
	git pull
	for i in $(REPOS); do (cd $$i; git pull); done

status:
	git status
	for i in $(REPOS); do (cd $$i; git status); done


